#!/usr/bin/env bash
# =============================================================================
# scripts/release-data-migration-check.sh — release gate for data migrations
#
# Answers one question before a release: if this branch changes migration SQL,
# is there a reviewed data-migration manifest (rows, idempotency, rehearsal,
# rollback, verification), and does it cover every DML migration?
#
# It is intentionally a static check: no DB, no network, no writes.
#
# Usage:
#   bash scripts/release-data-migration-check.sh [--base origin/main] [--head HEAD]
#                                                [--manifest FILE] [--contract FILE]
#                                                [--repo DIR] [--strict-schema]
#                                                [--warn-only] [--json]
#
# Defaults:
#   --base      origin/main
#   --head      HEAD
#   --manifest  docs/ops/releases/<VERSION>/data-migration.md (if VERSION exists)
#   --contract  docs/ops/releases/<VERSION>/data-migrations.yaml (if VERSION exists)
#
# Rules:
#   * no changed migrations                         -> PASS
#   * schema-only changes, no manifest              -> PASS + WARN:SCHEMA_ONLY_NO_MANIFEST
#     (``--strict-schema`` turns that warning into a failure)
#   * any changed migration with DML                -> YAML contract + Markdown
#     manifest REQUIRED; every DML file must be listed as legacy_schema_dml
#     (executed by m.Up), or the contract must place it outside the automatic
#     schema directory; contract must carry required_data_migrations/data_changes
#     (checksum/verification/recovery/consistency; single mode needs limits);
#     manifest must carry 影响行数 / 幂等 / 回滚 / 验证 and ## 数据版本与步进
#   * contract/manifest exists but keys/files are missing -> FAIL
#
# Output tokens: BASE / HEAD / VERSION / MIGRATION_FILES / SCHEMA_FILES /
#                DML_FILES / MANIFEST / CONTRACT / RESULT: PASS|WARN|FAIL
# Exit codes: 0 pass (WARN also 0), 1 fail, 2 usage/infra error.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
cd "$REPO_ROOT" || { echo "ERROR: cannot enter repo root: $REPO_ROOT" >&2; exit 2; }

BASE="origin/main"
HEAD_REF="HEAD"
MANIFEST=""
CONTRACT=""
REPO_DIR=""
STRICT_SCHEMA=0
WARN_ONLY=0
JSON=0

usage() {
  sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --base) BASE="${2:-}"; shift 2 || usage ;;
    --head) HEAD_REF="${2:-}"; shift 2 || usage ;;
    --manifest) MANIFEST="${2:-}"; shift 2 || usage ;;
    --contract) CONTRACT="${2:-}"; shift 2 || usage ;;
    --repo) REPO_DIR="${2:-}"; shift 2 || usage ;;
    --strict-schema) STRICT_SCHEMA=1; shift ;;
    --warn-only) WARN_ONLY=1; shift ;;
    --json) JSON=1; shift ;;
    -h|--help) usage ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage ;;
  esac
done

[ -n "$BASE" ] || { echo "ERROR: --base must not be empty" >&2; exit 2; }
[ -n "$HEAD_REF" ] || { echo "ERROR: --head must not be empty" >&2; exit 2; }

if [ -n "$REPO_DIR" ]; then
  REPO_ROOT="$(cd "$REPO_DIR" 2>/dev/null && pwd -P)" \
    || { echo "ERROR: repo not found: $REPO_DIR" >&2; exit 2; }
  cd "$REPO_ROOT" || { echo "ERROR: cannot enter repo: $REPO_ROOT" >&2; exit 2; }
fi

VERSION=""
if [ -f "$REPO_ROOT/VERSION" ]; then
  VERSION="$(tr -d '[:space:]' < "$REPO_ROOT/VERSION")"
fi
if [ -z "$MANIFEST" ]; then
  if [ -n "$VERSION" ]; then
    MANIFEST="docs/ops/releases/$VERSION/data-migration.md"
  else
    MANIFEST="docs/ops/releases/_template/data-migration.md"
  fi
fi
if [ -z "$CONTRACT" ]; then
  if [ -n "$VERSION" ]; then
    CONTRACT="docs/ops/releases/$VERSION/data-migrations.yaml"
  else
    CONTRACT="docs/ops/releases/_template/data-migrations.yaml"
  fi
fi

if ! git rev-parse --verify -q "$BASE^{commit}" >/dev/null; then
  echo "ERROR: base ref not found: $BASE (run git fetch first)" >&2
  exit 2
fi
if ! git rev-parse --verify -q "$HEAD_REF^{commit}" >/dev/null; then
  echo "ERROR: head ref not found: $HEAD_REF" >&2
  exit 2
fi

export RDM_BASE="$BASE" RDM_HEAD="$HEAD_REF" RDM_MANIFEST="$MANIFEST" \
  RDM_CONTRACT="$CONTRACT" RDM_VERSION="$VERSION" RDM_STRICT_SCHEMA="$STRICT_SCHEMA" \
  RDM_WARN_ONLY="$WARN_ONLY" RDM_JSON="$JSON"

python3 - <<'PY'
import json
import os
import re
import subprocess
import sys

try:
    import yaml
except ImportError:
    print("ERROR: PyYAML is required for the data-migration contract (pip install pyyaml)", file=sys.stderr)
    sys.exit(2)

base = os.environ["RDM_BASE"]
head = os.environ["RDM_HEAD"]
manifest = os.environ["RDM_MANIFEST"]
contract = os.environ["RDM_CONTRACT"]
version = os.environ.get("RDM_VERSION", "")
strict_schema = os.environ.get("RDM_STRICT_SCHEMA") == "1"
warn_only = os.environ.get("RDM_WARN_ONLY") == "1"
as_json = os.environ.get("RDM_JSON") == "1"


def run(args):
    return subprocess.run(args, capture_output=True, text=True)


def fail(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(2)


def strip_sql_comments(sql):
    sql = re.sub(r"/\*.*?\*/", " ", sql, flags=re.S)
    sql = re.sub(r"--[^\n]*", " ", sql)
    return sql


DML_RE = re.compile(
    r"\b(?:insert\s+into|update\s+[A-Za-z0-9_\"\.]+\s+set|delete\s+from|"
    r"truncate(?:\s+table)?|merge\s+into|create\s+table\s+.+?\s+as\s+select)\b",
    re.I | re.S,
)


def has_dml(path):
    r = run(["git", "show", f"{head}:{path}"])
    if r.returncode != 0:
        fail(f"cannot read {head}:{path}: {r.stderr.strip()}")
    return bool(DML_RE.search(strip_sql_comments(r.stdout)))


diff = run(["git", "diff", "--name-only", f"{base}...{head}", "--",
            "backend/database/migrations/*.up.sql"])
if diff.returncode != 0:
    fail(f"git diff failed for {base}...{head}: {diff.stderr.strip()}")

files = [line.strip() for line in diff.stdout.splitlines() if line.strip()]
dml_files = [f for f in files if has_dml(f)]
schema_files = [f for f in files if f not in dml_files]

errors = []
warnings = []
manifest_exists = bool(manifest) and os.path.isfile(manifest)
manifest_text = ""
if manifest_exists:
    manifest_text = open(manifest, encoding="utf-8").read()

contract_exists = bool(contract) and os.path.isfile(contract)
contract_data = None
if contract_exists:
    try:
        contract_data = yaml.safe_load(open(contract, encoding="utf-8")) or {}
        if not isinstance(contract_data, dict):
            errors.append(f"E_DATA_CONTRACT_INVALID:{contract}:not-a-mapping")
            contract_data = None
    except Exception as exc:  # noqa: BLE001 - surface parser detail
        errors.append(f"E_DATA_CONTRACT_INVALID:{contract}:{exc}")
        contract_data = None

REQUIRED_SECTIONS = ["## 变更清单", "## 数据版本与步进", "## 数据迁移", "## 重算", "## 预演", "## 回滚", "## 验证"]


def section(text, title):
    m = re.search(r"^" + re.escape(title) + r"\s*$", text, re.M)
    if not m:
        return ""
    rest = text[m.end():]
    nxt = re.search(r"^##\s+", rest, re.M)
    return rest[:nxt.start()] if nxt else rest


def nonempty(body):
    return bool(re.sub(r"<!--.*?-->", "", body, flags=re.S).strip())


if dml_files:
    if not manifest_exists:
        errors.append(f"E_DATA_MIGRATION_MANIFEST_MISSING:{manifest}")
    else:
        missing_sections = [s for s in REQUIRED_SECTIONS if s not in manifest_text]
        for s in missing_sections:
            errors.append(f"E_DATA_MIGRATION_SECTION_MISSING:{s}")
        for f in files:
            base_name = os.path.basename(f)
            if f not in manifest_text and base_name not in manifest_text:
                errors.append(f"E_DATA_MIGRATION_FILE_UNLISTED:{f}")
        data_body = section(manifest_text, "## 数据迁移")
        for token in ("影响行数", "幂等", "回滚", "验证"):
            if token not in data_body:
                errors.append(f"E_DATA_MIGRATION_TABLE_TOKEN_MISSING:{token}")
        version_body = section(manifest_text, "## 数据版本与步进")
        for token in ("数据版本", "步进"):
            if token not in version_body:
                errors.append(f"E_DATA_VERSION_SECTION_TOKEN_MISSING:{token}")
        for s in ("## 预演", "## 回滚", "## 验证"):
            if not nonempty(section(manifest_text, s)):
                errors.append(f"E_DATA_MIGRATION_SECTION_EMPTY:{s}")

    if not contract_exists:
        errors.append(f"E_DATA_CONTRACT_MISSING:{contract}")
    elif contract_data is not None:
        for key in ("release", "schema_version", "required_data_migrations", "data_changes"):
            if key not in contract_data:
                errors.append(f"E_DATA_CONTRACT_KEY_MISSING:{key}")
        required = contract_data.get("required_data_migrations") or []
        changes = contract_data.get("data_changes") or []
        if not isinstance(required, list) or not required:
            errors.append("E_DATA_CONTRACT_REQUIRED_SET_EMPTY")
        if not isinstance(changes, list) or not changes:
            errors.append("E_DATA_CONTRACT_DATA_CHANGES_EMPTY")
        valid_changes = [c for c in changes if isinstance(c, dict)]
        change_names = {c.get("name") for c in valid_changes if c.get("name")}
        # One name == one immutable definition (design §3 / §4.2): a contract
        # must not register the same step twice, even with identical content.
        for _dup in sorted({n for n in change_names
                            if sum(1 for c in valid_changes if c.get("name") == n) > 1}):
            errors.append(f"E_DATA_CONTRACT_DUPLICATE_NAME:{_dup}")
        for name in required:
            if name not in change_names:
                errors.append(f"E_DATA_CONTRACT_REQUIRED_NOT_DEFINED:{name}")

        # DML inside backend/database/migrations must be declared as legacy
        # (executed by m.Up), never as an independent migrate-data step.
        legacy_dml = {
            c.get("migration_file")
            for c in valid_changes
            if c.get("legacy_schema_dml") is True and c.get("migration_file")
        }
        for f in dml_files:
            if f not in legacy_dml:
                errors.append(f"E_DATA_CONTRACT_LEGACY_FLAG_MISSING:{f}")

        for c in valid_changes:
            name = c.get("name") or "<unnamed>"
            checksum = str(c.get("checksum") or "").strip()
            if not checksum or checksum.startswith("<"):
                errors.append(f"E_DATA_CONTRACT_CHECKSUM_MISSING:{name}")
            if not isinstance(c.get("data_version"), int):
                errors.append(f"E_DATA_CONTRACT_DATA_VERSION_MISSING:{name}")
            ctype = c.get("type")
            if ctype not in ("schema", "data", "recalc"):
                errors.append(f"E_DATA_CONTRACT_TYPE_INVALID:{name}")

            legacy = c.get("legacy_schema_dml") is True
            execution = c.get("execution") or {}
            if not isinstance(execution, dict):
                execution = {}
            mode = execution.get("mode")
            migration_file = str(c.get("migration_file") or "")
            artifact = c.get("artifact") or {}
            if not isinstance(artifact, dict):
                artifact = {}
            artifact_path = str(artifact.get("path") or migration_file)
            if not artifact_path:
                errors.append(f"E_DATA_CONTRACT_ARTIFACT_MISSING:{name}")
            if not str(artifact.get("sha256") or "").strip() or str(artifact.get("sha256")).startswith("<"):
                errors.append(f"E_DATA_CONTRACT_ARTIFACT_SHA_MISSING:{name}")

            if legacy:
                if mode != "schema_embedded":
                    errors.append(f"E_DATA_CONTRACT_LEGACY_MODE_INVALID:{name}")
                if not migration_file.startswith("backend/database/migrations/"):
                    errors.append(f"E_DATA_CONTRACT_LEGACY_PATH_INVALID:{name}")
                if c.get("applied_evidence") != "schema_embedded":
                    errors.append(f"E_DATA_CONTRACT_APPLIED_EVIDENCE_INVALID:{name}")
                if not isinstance(c.get("migration_version"), int):
                    errors.append(f"E_DATA_CONTRACT_MIGRATION_VERSION_MISSING:{name}")
            else:
                if mode == "schema_embedded":
                    errors.append(f"E_DATA_CONTRACT_LEGACY_MODE_CONFLICT:{name}")
                if artifact_path.startswith("backend/database/migrations/"):
                    errors.append(f"E_DATA_CONTRACT_DATA_MIGRATION_IN_SCHEMA_DIR:{name}")
                if c.get("applied_evidence") != "data_migration_runs":
                    errors.append(f"E_DATA_CONTRACT_APPLIED_EVIDENCE_INVALID:{name}")

            if mode == "single":
                for field in ("max_expected_rows", "max_duration_seconds",
                              "lock_timeout_seconds", "statement_timeout_seconds"):
                    if not isinstance(execution.get(field), int):
                        errors.append(f"E_DATA_CONTRACT_EXECUTION_LIMIT_MISSING:{name}:{field}")
            if not execution.get("consistency_strategy"):
                errors.append(f"E_DATA_CONTRACT_CONSISTENCY_MISSING:{name}")

            verification = c.get("verification")
            if not isinstance(verification, list) or not verification:
                errors.append(f"E_DATA_CONTRACT_VERIFICATION_MISSING:{name}")
            else:
                for v in verification:
                    if not isinstance(v, dict):
                        errors.append(f"E_DATA_CONTRACT_VERIFICATION_NOT_STRUCTURED:{name}")
                        continue
                    if not v.get("id") or not v.get("severity"):
                        errors.append(f"E_DATA_CONTRACT_VERIFICATION_FIELDS_MISSING:{name}")
                    assertion = v.get("assertion")
                    if not isinstance(assertion, dict) or not assertion.get("type") or "expected" not in assertion:
                        errors.append(f"E_DATA_CONTRACT_VERIFICATION_ASSERTION_MISSING:{name}")

            recovery = c.get("recovery") or {}
            if not isinstance(recovery, dict):
                recovery = {}
            if recovery.get("data_change_strategy") not in ("forward_fix", "reverse_sql"):
                errors.append(f"E_DATA_CONTRACT_RECOVERY_STRATEGY_INVALID:{name}")
            if not isinstance(recovery.get("compensation_required"), bool):
                errors.append(f"E_DATA_CONTRACT_COMPENSATION_FLAG_MISSING:{name}")
            if recovery.get("compensation_required") is True and not recovery.get("compensation_definition"):
                errors.append(f"E_DATA_CONTRACT_COMPENSATION_DEFINITION_MISSING:{name}")

            if ctype == "recalc":
                recalc = c.get("recalc") or {}
                if not isinstance(recalc, dict):
                    recalc = {}
                for field in ("algorithm_version", "policy_version", "input_revision", "strategy"):
                    if not recalc.get(field):
                        errors.append(f"E_DATA_CONTRACT_RECALC_FIELD_MISSING:{name}:{field}")

        # Dependency integrity / cycle detection (definitions are a DAG).
        graph = {}
        for c in valid_changes:
            name = c.get("name")
            if not name:
                continue
            deps = c.get("depends_on") or []
            if not isinstance(deps, list):
                errors.append(f"E_DATA_CONTRACT_DEPENDS_ON_INVALID:{name}")
                deps = []
            for dep in deps:
                if dep not in change_names:
                    errors.append(f"E_DATA_CONTRACT_DEPENDENCY_UNKNOWN:{name}:{dep}")
            graph[name] = deps

        visiting, visited = set(), set()

        def visit(node):
            if node in visiting:
                errors.append(f"E_DATA_CONTRACT_DEPENDENCY_CYCLE:{node}")
                return
            if node in visited:
                return
            visiting.add(node)
            for dep in graph.get(node, []):
                visit(dep)
            visiting.remove(node)
            visited.add(node)

        for node in graph:
            visit(node)

        disaster = contract_data.get("disaster_recovery") or {}
        if not isinstance(disaster, dict) or not all(
                disaster.get(k) for k in ("required", "method", "rpo", "rto")):
            errors.append("E_DATA_CONTRACT_DISASTER_RECOVERY_MISSING")
else:
    if schema_files and not manifest_exists:
        msg = f"WARN:SCHEMA_ONLY_NO_MANIFEST:{manifest}"
        if strict_schema:
            errors.append(msg)
        else:
            warnings.append(msg)
    elif schema_files and manifest_exists:
        # A manifest may be provided for a schema-only release; still require
        # the structural sections so it cannot be a stale placeholder.
        for s in REQUIRED_SECTIONS:
            if s not in manifest_text:
                warnings.append(f"WARN:DATA_MIGRATION_SECTION_MISSING:{s}")

result = "PASS"
if errors:
    result = "WARN" if warn_only else "FAIL"
elif warnings:
    result = "WARN" if warn_only else "PASS"

payload = {
    "base": base,
    "head": head,
    "version": version,
    "migration_files": files,
    "schema_files": schema_files,
    "dml_files": dml_files,
    "manifest": manifest if manifest_exists else None,
    "contract": contract if contract_exists else None,
    "errors": errors,
    "warnings": warnings,
    "result": result,
}

if as_json:
    print(json.dumps(payload, ensure_ascii=False, indent=2))
else:
    print(f"BASE={base}")
    print(f"HEAD={head}")
    print(f"VERSION={version or '-'}")
    print(f"MIGRATION_FILES={len(files)}")
    print(f"SCHEMA_FILES={len(schema_files)}")
    print(f"DML_FILES={len(dml_files)}")
    print(f"MANIFEST={manifest if manifest_exists else 'missing'}")
    print(f"CONTRACT={contract if contract_exists else 'missing'}")
    for msg in warnings:
        print(msg)
    for msg in errors:
        print(msg)
    print(f"RESULT: {result}")

if result == "FAIL":
    sys.exit(1)
sys.exit(0)
PY
