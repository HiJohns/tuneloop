#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3885.sh — evidence runner for #3885
#   Release data-migration gate for 1.0.192 (manifest + machine contract)
#
# Usage: bash scripts/verify-3885.sh <r1|r2|all> [row ...]
#   r1  docs/evidence/3885/R1-release-gate.txt
#       positive release gate PASS on 1.0.192 manifest/contract +
#       negative missing contract / missing manifest cases.
#   r2  docs/evidence/3885/R2-contract-integrity.txt
#       contract/manifest integrity: next-version target, artifact sha256,
#       canonical checksum, required set, legacy flag, 3 blocking
#       verifications, 7 manifest sections, changed migration listed +
#       tamper negatives (sha256 / placeholder checksum / missing section).
#   all  generate r1 then r2 and reconcile RESULT lines.
#
# Convention (#3046):
#   * First line provenance (verify_lib_provenance), last line RESULT: PASS|FAIL
#     via verify_lib_finish reconciliation against docs/evidence/3885/plan.md.
#   * Contract tokens live only in the plan's Evidence Contract table.
#   * Temporary files only under $REPO/tmp; trap cleans them up.
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2); shift ;;
    *)
      echo "usage: bash scripts/verify-3885.sh <r1|r2|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3885.sh <r1|r2|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3885
OUT_DIR="docs/evidence/$ISSUE"
BASE="d3d99c1892baa0cec5f592c0a529a49143652f84"
MANIFEST="docs/ops/releases/1.0.192/data-migration.md"
CONTRACT="docs/ops/releases/1.0.192/data-migrations.yaml"
MIGRATION_FILE="backend/database/migrations/20270102001_identity_review_merged_3876.up.sql"
EXPECTED_ARTIFACT_SHA="1b8331c9b2a625ca5675c7f1812fbc03574f828a7e0bbc92577783c253afe7db"
EXPECTED_CHECKSUM="b30ce6029fdcc6b1630242f22efd54cc44bddcd5feeec7a0db0b703b7ea02a5a"

mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts tracked product changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
NEG_MISSING_CONTRACT="tmp/verify-$ISSUE-nonexistent-contract.yaml"
NEG_MISSING_MANIFEST="tmp/verify-$ISSUE-nonexistent-manifest.md"
rm -f "$REPO/$NEG_MISSING_CONTRACT" "$REPO/$NEG_MISSING_MANIFEST"
trap 'rm -rf "$WORK"; rm -f "$REPO/$NEG_MISSING_CONTRACT" "$REPO/$NEG_MISSING_MANIFEST"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

check() { # name actual expected
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  info "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-release-gate.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-contract-integrity.txt" ;;
  esac
}

# ---------------------------------------------------------------------------
# r1: release-data-gate positive + missing contract/manifest negatives
# ---------------------------------------------------------------------------
row_r1() {
  local failed=0
  local gate_out="$WORK/r1-gate.out" rc=0
  bash "$REPO/scripts/release-data-gate.sh" --repo "$REPO" --env prerelease \
    --base "$BASE" --head HEAD --manifest "$MANIFEST" --contract "$CONTRACT" \
    > "$gate_out" 2>&1 || rc=$?
  info "r1_gate_rc=$rc"
  sed 's/^/# gate: /' "$gate_out"

  local gate_exit=1 gate_pass=0 mig_files=0 dml_files=0 manifest_found=0 contract_found=0 v
  if [ "$rc" -eq 0 ] && grep -qx 'GATE_EXIT=0' "$gate_out"; then gate_exit=0; fi
  if grep -qx 'RESULT: PASS' "$gate_out"; then gate_pass=1; fi
  v="$(sed -n 's/^MIGRATION_FILES=//p' "$gate_out" | tail -n 1)"
  [ "$v" = "1" ] && mig_files=1
  v="$(sed -n 's/^DML_FILES=//p' "$gate_out" | tail -n 1)"
  [ "$v" = "1" ] && dml_files=1
  grep -qx "MANIFEST=$MANIFEST" "$gate_out" && manifest_found=1
  grep -qx "CONTRACT=$CONTRACT" "$gate_out" && contract_found=1

  local neg_contract=0 neg_manifest=0 nrc=0 neg_out
  neg_out="$WORK/r1-neg-contract.out"
  nrc=0
  bash "$REPO/scripts/release-data-migration-check.sh" --repo "$REPO" \
    --base "$BASE" --head HEAD --manifest "$MANIFEST" \
    --contract "$NEG_MISSING_CONTRACT" > "$neg_out" 2>&1 || nrc=$?
  info "r1_neg_missing_contract_rc=$nrc"
  sed 's/^/# neg-contract: /' "$neg_out"
  if [ "$nrc" -eq 1 ] && grep -q 'E_DATA_CONTRACT_MISSING:' "$neg_out"; then neg_contract=1; fi

  neg_out="$WORK/r1-neg-manifest.out"
  nrc=0
  bash "$REPO/scripts/release-data-migration-check.sh" --repo "$REPO" \
    --base "$BASE" --head HEAD --manifest "$NEG_MISSING_MANIFEST" \
    --contract "$CONTRACT" > "$neg_out" 2>&1 || nrc=$?
  info "r1_neg_missing_manifest_rc=$nrc"
  sed 's/^/# neg-manifest: /' "$neg_out"
  if [ "$nrc" -eq 1 ] && grep -q 'E_DATA_MIGRATION_MANIFEST_MISSING:' "$neg_out"; then neg_manifest=1; fi

  check RDM_GATE_EXIT "$gate_exit" 0 || failed=1
  check RDM_GATE_PASS "$gate_pass" 1 || failed=1
  check RDM_MIGRATION_FILES "$mig_files" 1 || failed=1
  check RDM_DML_FILES "$dml_files" 1 || failed=1
  check RDM_MANIFEST_FOUND "$manifest_found" 1 || failed=1
  check RDM_CONTRACT_FOUND "$contract_found" 1 || failed=1
  check RDM_NEG_MISSING_CONTRACT "$neg_contract" 1 || failed=1
  check RDM_NEG_MISSING_MANIFEST "$neg_manifest" 1 || failed=1

  emit RDM_GATE_EXIT "$gate_exit"
  emit RDM_GATE_PASS "$gate_pass"
  emit RDM_MIGRATION_FILES "$mig_files"
  emit RDM_DML_FILES "$dml_files"
  emit RDM_MANIFEST_FOUND "$manifest_found"
  emit RDM_CONTRACT_FOUND "$contract_found"
  emit RDM_NEG_MISSING_CONTRACT "$neg_contract"
  emit RDM_NEG_MISSING_MANIFEST "$neg_manifest"
  emit R1_ROW_RC "$failed"
  return "$failed"
}

# ---------------------------------------------------------------------------
# r2: contract/manifest integrity + tamper negatives
# ---------------------------------------------------------------------------
row_r2() {
  local failed=0
  local tok_file="$WORK/r2-tokens.txt"
  local diag_out="$WORK/r2-diag.out"
  local pyrc=0

  VERIFY_REPO="$REPO" VERIFY_BASE="$BASE" VERIFY_MANIFEST="$MANIFEST" \
  VERIFY_CONTRACT="$CONTRACT" VERIFY_WORK="$WORK" \
  VERIFY_MIGRATION_FILE="$MIGRATION_FILE" \
  VERIFY_EXPECTED_SHA="$EXPECTED_ARTIFACT_SHA" \
  VERIFY_EXPECTED_CHECKSUM="$EXPECTED_CHECKSUM" \
  VERIFY_TOKEN_OUT="$tok_file" \
  python3 - > "$diag_out" 2>&1 <<'PY' || pyrc=$?
import hashlib
import json
import os
import re
import subprocess
import sys

REPO = os.environ["VERIFY_REPO"]
BASE = os.environ["VERIFY_BASE"]
MANIFEST = os.environ["VERIFY_MANIFEST"]
CONTRACT = os.environ["VERIFY_CONTRACT"]
WORK = os.environ["VERIFY_WORK"]
MIGRATION_FILE = os.environ["VERIFY_MIGRATION_FILE"]
EXPECTED_SHA = os.environ["VERIFY_EXPECTED_SHA"]
EXPECTED_CHECKSUM = os.environ["VERIFY_EXPECTED_CHECKSUM"]
TOKEN_OUT = os.environ["VERIFY_TOKEN_OUT"]

REQUIRED_SECTIONS = [
    "## 变更清单",
    "## 数据版本与步进",
    "## 数据迁移",
    "## 重算",
    "## 预演",
    "## 回滚",
    "## 验证",
]
EXPECTED_VERIFY_IDS = {
    "identity_pending_one_per_user",
    "second_doc_verified_requires_primary",
    "legacy_identity_pending_zero",
}
TOKEN_KEYS = [
    "RDM_NEXT_VERSION_MATCH",
    "RDM_ARTIFACT_SHA_OK",
    "RDM_CHECKSUM_OK",
    "RDM_REQUIRED_SET_OK",
    "RDM_LEGACY_FLAG_OK",
    "RDM_BLOCKING_VERIFICATIONS",
    "RDM_SECTIONS_OK",
    "RDM_CHANGED_FILES_LISTED",
    "RDM_NEG_TAMPER_REJECTED",
    "RDM_NEG_SECTION_REJECTED",
    "RDM_NEG_CHECKSUM_REJECTED",
]
RESULTS = {k: 0 for k in TOKEN_KEYS}


def diag(msg):
    print(f"# r2: {msg}")


def run(cmd):
    return subprocess.run(cmd, cwd=REPO, capture_output=True, text=True)


def bump_patch(version):
    parts = (version or "").strip().split(".")
    if len(parts) != 3 or not all(p.isdigit() for p in parts):
        return None
    return f"{parts[0]}.{parts[1]}.{int(parts[2]) + 1}"


def origin_main_version():
    r = run(["git", "show", "origin/main:VERSION"])
    if r.returncode != 0:
        return None
    return r.stdout.strip()


def migration_sha():
    r = subprocess.run(
        ["git", "show", f"HEAD:{MIGRATION_FILE}"],
        cwd=REPO,
        capture_output=True,
    )
    if r.returncode == 0:
        return hashlib.sha256(r.stdout).hexdigest()
    with open(os.path.join(REPO, MIGRATION_FILE), "rb") as handle:
        return hashlib.sha256(handle.read()).hexdigest()


def load_yaml(path):
    import yaml

    with open(path, encoding="utf-8") as handle:
        return yaml.safe_load(handle) or {}


def section_body(text, title):
    match = re.search(r"^" + re.escape(title) + r"\s*$", text, re.M)
    if not match:
        return None
    rest = text[match.end():]
    nxt = re.search(r"^##\s+", rest, re.M)
    return rest[: nxt.start()] if nxt else rest


def sections_ok(text):
    pos = -1
    for title in REQUIRED_SECTIONS:
        match = re.search(r"^" + re.escape(title) + r"\s*$", text, re.M)
        if not match:
            return False
        if match.start() <= pos:
            return False
        pos = match.start()
        body = section_body(text, title)
        if body is None or not re.sub(r"<!--.*?-->", "", body, flags=re.S).strip():
            return False
    data_body = section_body(text, "## 数据迁移") or ""
    for token in ("影响行数", "幂等", "回滚", "验证"):
        if token not in data_body:
            return False
    version_body = section_body(text, "## 数据版本与步进") or ""
    for token in ("数据版本", "步进"):
        if token not in version_body:
            return False
    return True


def validate(contract_path, manifest_path, changed_files):
    out = {
        "next_version_match": 0,
        "artifact_sha_ok": 0,
        "checksum_ok": 0,
        "required_set_ok": 0,
        "legacy_flag_ok": 0,
        "blocking_verifications": 0,
        "sections_ok": 0,
        "changed_files_listed": 0,
    }
    try:
        cdata = load_yaml(contract_path)
    except Exception as exc:  # noqa: BLE001 - surface diagnostic
        diag(f"contract load failed: {exc}")
        return out
    if not isinstance(cdata, dict):
        diag("contract is not a mapping")
        return out

    try:
        origin_v = origin_main_version()
        next_v = bump_patch(origin_v) if origin_v else None
        diag(f"origin_main_version={origin_v} next_version={next_v} contract_release={cdata.get('release')}")
        if next_v == "1.0.192" and str(cdata.get("release")) == "1.0.192":
            out["next_version_match"] = 1
    except Exception as exc:  # noqa: BLE001
        diag(f"version check failed: {exc}")

    changes = cdata.get("data_changes") or []
    change = changes[0] if isinstance(changes, list) and changes and isinstance(changes[0], dict) else {}
    artifact = change.get("artifact") if isinstance(change.get("artifact"), dict) else {}
    execution = change.get("execution") if isinstance(change.get("execution"), dict) else {}
    executor = change.get("executor") if isinstance(change.get("executor"), dict) else {}

    try:
        actual_sha = migration_sha()
        contract_sha = str(artifact.get("sha256") or "")
        diag(f"artifact_sha actual={actual_sha} contract={contract_sha}")
        if contract_sha == actual_sha and actual_sha == EXPECTED_SHA:
            out["artifact_sha_ok"] = 1
    except Exception as exc:  # noqa: BLE001
        diag(f"artifact sha check failed: {exc}")
        actual_sha = ""

    try:
        obj = {
            "applied_evidence": change.get("applied_evidence"),
            "artifact_sha256": actual_sha,
            "data_version": change.get("data_version"),
            "depends_on": change.get("depends_on") if isinstance(change.get("depends_on"), list) else [],
            "executor_digest": executor.get("digest"),
            "legacy_schema_dml": change.get("legacy_schema_dml"),
            "migration_file": change.get("migration_file"),
            "migration_version": change.get("migration_version"),
            "name": change.get("name"),
            "type": change.get("type"),
        }
        canonical = json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
        calc = "sha256:" + hashlib.sha256(canonical.encode("utf-8")).hexdigest()
        contract_checksum = str(change.get("checksum") or "")
        diag(f"checksum calc={calc} contract={contract_checksum}")
        if contract_checksum == calc and calc == "sha256:" + EXPECTED_CHECKSUM:
            out["checksum_ok"] = 1
    except Exception as exc:  # noqa: BLE001
        diag(f"checksum check failed: {exc}")

    required = cdata.get("required_data_migrations")
    names = [c.get("name") for c in changes if isinstance(c, dict)]
    if required == ["identity_review_merged_3876"] and names == ["identity_review_merged_3876"]:
        out["required_set_ok"] = 1

    if (
        change.get("legacy_schema_dml") is True
        and execution.get("mode") == "schema_embedded"
        and bool(execution.get("consistency_strategy"))
        and change.get("applied_evidence") == "schema_embedded"
        and isinstance(change.get("migration_version"), int)
        and change.get("migration_version") == 20270102001
        and change.get("migration_file") == MIGRATION_FILE
        and str(artifact.get("path") or "") == MIGRATION_FILE
        and executor.get("version") == "1.0.192"
        and executor.get("digest") == "schema_embedded:m.Up"
    ):
        out["legacy_flag_ok"] = 1

    verification = change.get("verification")
    if isinstance(verification, list) and len(verification) == 3:
        seen = set()
        for item in verification:
            if not isinstance(item, dict):
                continue
            assertion = item.get("assertion")
            if item.get("severity") != "blocking":
                continue
            if not isinstance(assertion, dict) or assertion.get("type") != "sql_scalar":
                continue
            if assertion.get("expected") != 0 or not assertion.get("query"):
                continue
            if not item.get("description"):
                continue
            vid = item.get("id")
            if vid in EXPECTED_VERIFY_IDS and vid not in seen:
                seen.add(vid)
        out["blocking_verifications"] = len(seen)

    try:
        with open(manifest_path, encoding="utf-8") as handle:
            mtext = handle.read()
        if sections_ok(mtext):
            out["sections_ok"] = 1
        if changed_files and all(
            (f in mtext) or (os.path.basename(f) in mtext) for f in changed_files
        ):
            out["changed_files_listed"] = 1
    except Exception as exc:  # noqa: BLE001
        diag(f"manifest check failed: {exc}")

    return out


def check_script(manifest_path, contract_path):
    r = subprocess.run(
        [
            "bash",
            os.path.join(REPO, "scripts/release-data-migration-check.sh"),
            "--repo",
            REPO,
            "--base",
            BASE,
            "--head",
            "HEAD",
            "--manifest",
            manifest_path,
            "--contract",
            contract_path,
        ],
        cwd=REPO,
        capture_output=True,
        text=True,
    )
    return r.returncode, (r.stdout or "") + (r.stderr or "")


def main():
    import yaml

    contract_abs = os.path.join(REPO, CONTRACT)
    manifest_abs = os.path.join(REPO, MANIFEST)
    diff = run(
        [
            "git",
            "diff",
            "--name-only",
            f"{BASE}...HEAD",
            "--",
            "backend/database/migrations/*.up.sql",
        ]
    )
    changed_files = [ln.strip() for ln in diff.stdout.splitlines() if ln.strip()]
    diag(f"changed_migrations={changed_files}")

    try:
        with open(manifest_abs, encoding="utf-8") as handle:
            manifest_text = handle.read()
        with open(contract_abs, encoding="utf-8") as handle:
            contract_data = yaml.safe_load(handle) or {}
    except Exception as exc:  # noqa: BLE001
        diag(f"load original files failed: {exc}")
        return

    original = validate(contract_abs, manifest_abs, changed_files)
    diag(f"original={original}")
    RESULTS["RDM_NEXT_VERSION_MATCH"] = original["next_version_match"]
    RESULTS["RDM_ARTIFACT_SHA_OK"] = original["artifact_sha_ok"]
    RESULTS["RDM_CHECKSUM_OK"] = original["checksum_ok"]
    RESULTS["RDM_REQUIRED_SET_OK"] = original["required_set_ok"]
    RESULTS["RDM_LEGACY_FLAG_OK"] = original["legacy_flag_ok"]
    RESULTS["RDM_BLOCKING_VERIFICATIONS"] = original["blocking_verifications"]
    RESULTS["RDM_SECTIONS_OK"] = original["sections_ok"]
    RESULTS["RDM_CHANGED_FILES_LISTED"] = original["changed_files_listed"]

    # Negative 1: tamper artifact sha256 -> R2's own validator rejects it.
    try:
        tampered = json.loads(json.dumps(contract_data))
        tampered["data_changes"][0]["artifact"]["sha256"] = "0" * 64
        tampered_sha_path = os.path.join(WORK, "tampered-sha.yaml")
        with open(tampered_sha_path, "w", encoding="utf-8") as handle:
            yaml.safe_dump(tampered, handle, sort_keys=False, allow_unicode=True)
        tampered_res = validate(tampered_sha_path, manifest_abs, changed_files)
        diag(f"tampered_sha artifact_sha_ok={tampered_res['artifact_sha_ok']}")
        if original["artifact_sha_ok"] == 1 and tampered_res["artifact_sha_ok"] == 0:
            RESULTS["RDM_NEG_TAMPER_REJECTED"] = 1
    except Exception as exc:  # noqa: BLE001
        diag(f"tamper sha negative failed: {exc}")

    # Negative 2: placeholder checksum -> gate rejects checksum missing.
    try:
        tampered = json.loads(json.dumps(contract_data))
        tampered["data_changes"][0]["checksum"] = "<tampered>"
        tampered_checksum_path = os.path.join(WORK, "tampered-checksum.yaml")
        with open(tampered_checksum_path, "w", encoding="utf-8") as handle:
            yaml.safe_dump(tampered, handle, sort_keys=False, allow_unicode=True)
        rc, out = check_script(manifest_abs, tampered_checksum_path)
        diag(f"neg_checksum rc={rc} has_error={'E_DATA_CONTRACT_CHECKSUM_MISSING' in out}")
        if rc == 1 and "E_DATA_CONTRACT_CHECKSUM_MISSING" in out:
            RESULTS["RDM_NEG_CHECKSUM_REJECTED"] = 1
    except Exception as exc:  # noqa: BLE001
        diag(f"tamper checksum negative failed: {exc}")

    # Negative 3: manifest missing ## 数据迁移 section -> gate rejects section.
    try:
        tampered_manifest = re.sub(
            r"^## 数据迁移\s*$.*?(?=^##\s+)",
            "",
            manifest_text,
            count=1,
            flags=re.M | re.S,
        )
        tampered_manifest_path = os.path.join(WORK, "tampered-manifest.md")
        with open(tampered_manifest_path, "w", encoding="utf-8") as handle:
            handle.write(tampered_manifest)
        rc, out = check_script(tampered_manifest_path, contract_abs)
        diag(f"neg_section rc={rc} has_error={'E_DATA_MIGRATION_SECTION_MISSING' in out}")
        if rc == 1 and "E_DATA_MIGRATION_SECTION_MISSING" in out:
            RESULTS["RDM_NEG_SECTION_REJECTED"] = 1
    except Exception as exc:  # noqa: BLE001
        diag(f"tamper section negative failed: {exc}")

    diag(f"results={RESULTS}")


try:
    main()
except Exception as exc:  # noqa: BLE001
    diag(f"runner error: {exc}")
finally:
    with open(TOKEN_OUT, "w", encoding="utf-8") as handle:
        for key in TOKEN_KEYS:
            handle.write(f"{key}={RESULTS.get(key, 0)}\n")
PY

  info "r2_python_rc=$pyrc"
  cat "$diag_out"
  if [ "$pyrc" -ne 0 ]; then failed=1; fi
  [ -f "$tok_file" ] || : > "$tok_file"

  local key val expected
  for key in RDM_NEXT_VERSION_MATCH RDM_ARTIFACT_SHA_OK RDM_CHECKSUM_OK \
             RDM_REQUIRED_SET_OK RDM_LEGACY_FLAG_OK RDM_BLOCKING_VERIFICATIONS \
             RDM_SECTIONS_OK RDM_CHANGED_FILES_LISTED RDM_NEG_TAMPER_REJECTED \
             RDM_NEG_SECTION_REJECTED RDM_NEG_CHECKSUM_REJECTED; do
    val="$(sed -n "s/^${key}=//p" "$tok_file" | tail -n 1)"
    [ -n "$val" ] || val=0
    emit "$key" "$val"
    if [ "$key" = "RDM_BLOCKING_VERIFICATIONS" ]; then expected=3; else expected=1; fi
    check "$key" "$val" "$expected" || failed=1
  done
  emit R2_ROW_RC "$failed"
  return "$failed"
}

# ---------------------------------------------------------------------------
# artifact finalization / contract reconciliation
# ---------------------------------------------------------------------------
strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
    else
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
      rc=1
    fi
  done
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    "row_$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^CHECK:.*MISMATCH' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
