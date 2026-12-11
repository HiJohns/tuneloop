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
#                                                [--manifest FILE] [--repo DIR]
#                                                [--strict-schema] [--warn-only] [--json]
#
# Defaults:
#   --base      origin/main
#   --head      HEAD
#   --manifest  docs/ops/releases/<VERSION>/data-migration.md (if VERSION exists)
#
# Rules:
#   * no changed migrations                         -> PASS
#   * schema-only changes, no manifest              -> PASS + WARN:SCHEMA_ONLY_NO_MANIFEST
#     (``--strict-schema`` turns that warning into a failure)
#   * any changed migration with DML                -> manifest REQUIRED; every DML
#     file must be listed; required sections and the data-migration table must
#     mention 影响行数 / 幂等 / 回滚 / 验证; ## 数据版本与步进 must record
#     the target/current data version and stepwise plan
#   * manifest exists but sections/files are missing -> FAIL
#
# Output tokens: BASE / HEAD / VERSION / MIGRATION_FILES / SCHEMA_FILES /
#                DML_FILES / MANIFEST / RESULT: PASS|WARN|FAIL
# Exit codes: 0 pass (WARN also 0), 1 fail, 2 usage/infra error.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
cd "$REPO_ROOT" || { echo "ERROR: cannot enter repo root: $REPO_ROOT" >&2; exit 2; }

BASE="origin/main"
HEAD_REF="HEAD"
MANIFEST=""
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

if ! git rev-parse --verify -q "$BASE^{commit}" >/dev/null; then
  echo "ERROR: base ref not found: $BASE (run git fetch first)" >&2
  exit 2
fi
if ! git rev-parse --verify -q "$HEAD_REF^{commit}" >/dev/null; then
  echo "ERROR: head ref not found: $HEAD_REF" >&2
  exit 2
fi

export RDM_BASE="$BASE" RDM_HEAD="$HEAD_REF" RDM_MANIFEST="$MANIFEST" \
  RDM_VERSION="$VERSION" RDM_STRICT_SCHEMA="$STRICT_SCHEMA" \
  RDM_WARN_ONLY="$WARN_ONLY" RDM_JSON="$JSON"

python3 - <<'PY'
import json
import os
import re
import subprocess
import sys

base = os.environ["RDM_BASE"]
head = os.environ["RDM_HEAD"]
manifest = os.environ["RDM_MANIFEST"]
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
    for msg in warnings:
        print(msg)
    for msg in errors:
        print(msg)
    print(f"RESULT: {result}")

if result == "FAIL":
    sys.exit(1)
sys.exit(0)
PY
