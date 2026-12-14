#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3306.sh — evidence runner for #3306
#   [Phase 1A] 处理 main 历史基线：1.0.130 site_type_enum_3256 清单
#
# 用法：bash scripts/verify-3306.sh <r1|r2|r3|r4|r5> [r1 ...]
#   r1  docs/evidence/3306/R1-gate.txt
#       release-data-migration-check 正例（--base origin/main）+ 两条负例：
#       RDM_GATE_EXIT / RDM_GATE_RESULT_PASS / RDM_DML_FILES / RDM_UNLISTED_FILES /
#       RDM_NEG_MISSING_MANIFEST_FAILED / RDM_NEG_LEGACY_FLAG_FAILED
#   r2  docs/evidence/3306/R2-contract.txt
#       合同语义（PyYAML + 规范化 checksum 重算）+ 两条篡改负例：
#       RDM_STEPS / RDM_REQUIRED_SET / RDM_LEGACY_FLAG_TRUE / RDM_MODE_SCHEMA_EMBEDDED /
#       RDM_APPLIED_EVIDENCE_SCHEMA_EMBEDDED / RDM_MIGRATION_VERSION_MATCH /
#       RDM_MIGRATION_FILE_MATCH / RDM_NO_INDEPENDENT_DUPLICATE / RDM_VERIFICATION_BLOCKING /
#       RDM_NULL_BRANCH / RDM_CONSERVATION / RDM_RECOVERY_REVERSE_SQL /
#       RDM_COMPENSATION_DEFINED / RDM_DISASTER_RECOVERY / RDM_PLACEHOLDER_FREE /
#       RDM_ARTIFACT_SHA_MATCH / RDM_CHECKSUM_MATCH /
#       RDM_NEG_CHECKSUM_TAMPER_DETECTED / RDM_NEG_DUP_INDEPENDENT_DETECTED
#   r3  docs/evidence/3306/R3-manifest.txt
#       人工清单结构与预演记录 + 两条伪造负例：
#       MAN_SECTIONS / MAN_MIGRATION_LISTED / MAN_DATA_TABLE_TOKENS /
#       MAN_VERSION_TOKENS / MAN_APPLIED_EVIDENCE_SCHEMA / MAN_NO_RUNS_REQUIRED /
#       MAN_NULL_BRANCH_SQL / MAN_CONSERVATION_SQL / MAN_REHEARSAL_RECORDED /
#       MAN_REHEARSAL_DB_SNAPSHOT / MAN_INVENTORY_PRESENT /
#       MAN_NEG_EMPTY_SECTION_DETECTED / MAN_NEG_FAKE_REHEARSAL_DETECTED
#   r4  docs/evidence/3306/R4-consistency.txt
#       跨源一致（VERSION 目录 / schema_version / 合同↔清单 / down.sql / 设计文档模板）+ 漂移负例：
#       VER_DIR_MATCH / RDM_SCHEMA_VERSION_IS_MAX / MAN_CONTRACT_STEP_MATCH /
#       MAN_CONTRACT_SHA_MATCH / DOWN_FILE_PRESENT / DESIGN_DOC_PRESENT /
#       TEMPLATE_PRESENT / NEG_MIGRATION_TAMPER_DETECTED
#       + 合同外负例（临时副本，非合同 token）：NEG_VER_DIR_MATCH /
#         NEG_VER_DIR_TAMPER_DETECTED（VERSION 副本 1.0.131）
#   r5  docs/evidence/3306/R5-preprod.txt
#       预生产快照库只读 Applied Evidence + 业务验证 + 与清单记录一致性：
#       REH_DB_SNAPSHOT / REH_SM_APPLIED / REH_SM_DIRTY / REH_SM_ROWS / REH_UNKNOWN /
#       REH_ENUM_SUM_EQ_TOTAL / REH_ARTIFACT_SHA_MATCH / MAN_REHEARSAL_MATCH_LIVE
#       + 合同外负例（临时清单副本 `sites` 总行数 9→8，非合同 token）：
#         NEG_REAL_MANIFEST_MATCH_LIVE / NEG_TAMPERED_MANIFEST_MATCH_LIVE /
#         NEG_TAMPERED_MANIFEST_DETECTED
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 每个模式自己写 docs/evidence/3306/<artifact>，调用方不需要重定向。
#   * 只读：git / python3 / sha256sum / ssh + SELECT；无 DB 写入、无 go/npm/make。
#   * 预生产不可达 → R5 判红（禁止用 pending / 伪造数值冒充）。
# =============================================================================
set -uo pipefail

ISSUE=3306
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

VERSION_FILE="VERSION"
CONTRACT="docs/ops/releases/1.0.130/data-migrations.yaml"
MANIFEST="docs/ops/releases/1.0.130/data-migration.md"
DESIGN_DOC="docs/ops/release-data-migration.md"
TEMPLATE_MD="docs/ops/releases/_template/data-migration.md"
TEMPLATE_YAML="docs/ops/releases/_template/data-migrations.yaml"
GATE="scripts/release-data-migration-check.sh"
DML_FILE="backend/database/migrations/20261209001_site_type_enum_3256.up.sql"
DOWN_FILE="backend/database/migrations/20261209001_site_type_enum_3256.down.sql"
PREPROD_DB="tuneloop_pre_snapshot"

MODES=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-5]) MODES+=("$1"); shift ;;
    -h|--help) sed -n '2,38p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5> [r1 ...]" >&2; exit 2 ;;
  esac
done
[ "${#MODES[@]}" -gt 0 ] || { echo "usage: $0 <r1|r2|r3|r4|r5> [r1 ...]" >&2; exit 2; }

WORK="$(mktemp -d "$REPO_ROOT/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# tok <file> <TOKEN> — 取 `NAME=<int>` 行的最后一次取值；缺失一律 `-`
tok() {
  local value
  value="$(grep -hoE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

# expect <TOKEN> <actual> <expected>
expect() {
  local actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$1" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" "$expected"
  return 1
}

# ---------------------------------------------------------------------------
# r1：发布门禁正例 + 负例（缺清单 / legacy 标记缺失）
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local pos_log="$WORK/r1-positive.log" miss_log="$WORK/r1-neg-missing.log" legacy_log="$WORK/r1-neg-legacy.log"
  # 负例路径一律用仓库相对路径：产物需跨节点可读（绝对临时路径只有本机存在）。
  local work_rel="${WORK#"$REPO_ROOT"/}"
  local pos_rc miss_rc legacy_rc failed=0

  bash "$GATE" --base origin/main --head HEAD > "$pos_log" 2>&1
  pos_rc=$?
  printf '# --- %s --base origin/main --head HEAD (exit=%s) ---\n' "$GATE" "$pos_rc"
  cat "$pos_log"

  bash "$GATE" --base origin/main --head HEAD --manifest "$work_rel/absent-manifest.md" > "$miss_log" 2>&1
  miss_rc=$?
  printf '# --- negative: --manifest %s (exit=%s) ---\n' "$work_rel/absent-manifest.md" "$miss_rc"
  cat "$miss_log"

  python3 - "$CONTRACT" "$WORK/contract-legacy-false.yaml" <<'PY'
import sys
import yaml

src, dst = sys.argv[1], sys.argv[2]
data = yaml.safe_load(open(src, encoding="utf-8"))
for change in data.get("data_changes") or []:
    if isinstance(change, dict) and change.get("legacy_schema_dml") is True:
        change["legacy_schema_dml"] = False
        change.setdefault("execution", {})["mode"] = "single"
yaml.safe_dump(data, open(dst, "w", encoding="utf-8"), allow_unicode=True, sort_keys=False)
PY
  bash "$GATE" --base origin/main --head HEAD --contract "$work_rel/contract-legacy-false.yaml" > "$legacy_log" 2>&1
  legacy_rc=$?
  printf '# --- negative: legacy_schema_dml=false (%s, exit=%s) ---\n' "$work_rel/contract-legacy-false.yaml" "$legacy_rc"
  cat "$legacy_log"

  local dml_files unlisted result_pass miss_failed legacy_failed
  dml_files="$(grep -oE '^DML_FILES=[0-9]+' "$pos_log" | tail -n 1 | cut -d= -f2)"
  [ -n "$dml_files" ] || dml_files="-"
  unlisted="$(grep -cE 'E_DATA_MIGRATION_FILE_UNLISTED' "$pos_log" 2>/dev/null || true)"
  [ -n "$unlisted" ] || unlisted="-"
  if grep -qE '^RESULT: PASS$' "$pos_log"; then result_pass=1; else result_pass=0; fi
  if [ "$miss_rc" = "1" ] && grep -qE 'E_DATA_MIGRATION_MANIFEST_MISSING' "$miss_log"; then
    miss_failed=1
  else
    miss_failed=0
  fi
  if [ "$legacy_rc" = "1" ] && grep -qE 'E_DATA_CONTRACT_LEGACY_FLAG_MISSING' "$legacy_log"; then
    legacy_failed=1
  else
    legacy_failed=0
  fi

  emit RDM_GATE_EXIT "$pos_rc"
  emit RDM_GATE_RESULT_PASS "$result_pass"
  emit RDM_DML_FILES "$dml_files"
  emit RDM_UNLISTED_FILES "$unlisted"
  emit RDM_NEG_MISSING_MANIFEST_FAILED "$miss_failed"
  emit RDM_NEG_LEGACY_FLAG_FAILED "$legacy_failed"

  expect RDM_GATE_EXIT "$pos_rc" 0 || failed=1
  expect RDM_GATE_RESULT_PASS "$result_pass" 1 || failed=1
  expect RDM_DML_FILES "$dml_files" 1 || failed=1
  expect RDM_UNLISTED_FILES "$unlisted" 0 || failed=1
  expect RDM_NEG_MISSING_MANIFEST_FAILED "$miss_failed" 1 || failed=1
  expect RDM_NEG_LEGACY_FLAG_FAILED "$legacy_failed" 1 || failed=1

  return "$failed"
}

# ---------------------------------------------------------------------------
# r2：合同语义（含规范化 checksum 重算与篡改负例）
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local contract_log="$WORK/r2-contract.log" neg_log="$WORK/r2-negatives.log"
  local contract_rc=0

  python3 - "$CONTRACT" "$DML_FILE" <<'PY' > "$contract_log" 2>&1
import hashlib
import json
import re
import subprocess
import sys

import yaml

contract_path, dml_file = sys.argv[1], sys.argv[2]


def emit(token, value):
    print(f"{token}={value}")


def canonical_checksum(change):
    body = {k: v for k, v in change.items() if k != "checksum"}
    blob = json.dumps(body, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return "sha256:" + hashlib.sha256(blob.encode("utf-8")).hexdigest()


def file_sha256(path):
    with open(path, "rb") as handle:
        return hashlib.sha256(handle.read()).hexdigest()


def placeholders(data):
    found = []

    def walk(node, path):
        if isinstance(node, dict):
            for key, value in node.items():
                walk(value, f"{path}.{key}" if path else str(key))
        elif isinstance(node, list):
            for index, value in enumerate(node):
                walk(value, f"{path}[{index}]")
        elif isinstance(node, str) and re.search(r"<[A-Za-z0-9_-]+>", node):
            found.append(f"{path}={node}")

    walk(data, "")
    return found


def independent_duplicates(data):
    seen = {}
    dupes = []
    for change in data.get("data_changes") or []:
        if not isinstance(change, dict):
            continue
        target = str(change.get("migration_file") or change.get("artifact", {}).get("path") or "")
        if not target:
            continue
        legacy = change.get("legacy_schema_dml") is True
        if legacy:
            continue
        if target in seen:
            dupes.append(f"{change.get('name')}<->{seen[target]}:{target}")
        seen[target] = str(change.get("name"))
    # 同一 migration 被登记为 legacy 与独立执行各一次也算重复
    legacy_targets = {
        str(c.get("migration_file"))
        for c in (data.get("data_changes") or [])
        if isinstance(c, dict) and c.get("legacy_schema_dml") is True and c.get("migration_file")
    }
    for target in list(seen):
        if target in legacy_targets:
            dupes.append(f"independent+legacy:{target}")
    return dupes


def checksum_mismatches(data):
    bad = []
    for change in data.get("data_changes") or []:
        if not isinstance(change, dict):
            continue
        declared = str(change.get("checksum") or "")
        if declared != canonical_checksum(change):
            bad.append(str(change.get("name")))
    return bad


data = yaml.safe_load(open(contract_path, encoding="utf-8")) or {}
changes = [c for c in (data.get("data_changes") or []) if isinstance(c, dict)]
required = data.get("required_data_migrations") or []

emit("RDM_STEPS", len(changes))
emit("RDM_REQUIRED_SET", len(required))
emit("RDM_LEGACY_FLAG_TRUE", int(len(changes) == 1 and changes[0].get("legacy_schema_dml") is True))
emit("RDM_MODE_SCHEMA_EMBEDDED", int(all((c.get("execution") or {}).get("mode") == "schema_embedded"
                                          for c in changes) and bool(changes)))
emit("RDM_APPLIED_EVIDENCE_SCHEMA_EMBEDDED",
     int(all(c.get("applied_evidence") == "schema_embedded" for c in changes) and bool(changes)))

version_match = 1
for change in changes:
    file_name = str(change.get("migration_file") or "")
    match = re.match(r"^backend/database/migrations/(\d+)_", file_name)
    expected = int(match.group(1)) if match else -1
    if change.get("migration_version") != expected:
        version_match = 0
emit("RDM_MIGRATION_VERSION_MATCH", version_match)

diff = subprocess.run(
    ["git", "diff", "--name-only", "origin/main...HEAD", "--", "backend/database/migrations/*.up.sql"],
    capture_output=True, text=True)
dml_files = [line.strip() for line in diff.stdout.splitlines() if line.strip()]
# 用与门禁相同的 DML 判定（只认真正含 DML 的文件）
import importlib.util  # noqa: E402

rule = re.compile(r"\b(?:insert\s+into|update\s+[A-Za-z0-9_\"\.]+\s+set|delete\s+from|"
                  r"truncate(?:\s+table)?|merge\s+into|create\s+table\s+.+?\s+as\s+select)\b",
                  re.I | re.S)


def has_dml(path):
    show = subprocess.run(["git", "show", f"HEAD:{path}"], capture_output=True, text=True)
    return bool(rule.search(show.stdout))


actual_dml = [f for f in dml_files if has_dml(f)]
declared = {str(c.get("migration_file")) for c in changes}
emit("RDM_MIGRATION_FILE_MATCH", int(bool(actual_dml) and set(actual_dml) == declared))

emit("RDM_NO_INDEPENDENT_DUPLICATE", int(not independent_duplicates(data)))

verification = []
for change in changes:
    verification.extend([v for v in (change.get("verification") or []) if isinstance(v, dict)])
blocking = [v for v in verification if v.get("severity") == "blocking"]
emit("RDM_VERIFICATION_BLOCKING", len(blocking))
queries = [str((v.get("assertion") or {}).get("query") or "") for v in verification]
emit("RDM_NULL_BRANCH", int(any("type IS NULL" in q for q in queries)))
emit("RDM_CONSERVATION",
     int(any("SELECT COUNT(*) FROM sites)" in q and "type IN (" in q for q in queries)))

recovery = (changes[0].get("recovery") or {}) if changes else {}
emit("RDM_RECOVERY_REVERSE_SQL", int(recovery.get("data_change_strategy") == "reverse_sql"))
emit("RDM_COMPENSATION_DEFINED",
     int(recovery.get("compensation_required") is True and bool(recovery.get("compensation_definition"))))

disaster = data.get("disaster_recovery") or {}
emit("RDM_DISASTER_RECOVERY",
     int(all(disaster.get(key) for key in ("required", "method", "rpo", "rto"))))

found_placeholders = placeholders(data)
for item in found_placeholders:
    print(f"PLACEHOLDER:{item}")
emit("RDM_PLACEHOLDER_FREE", int(not found_placeholders))

artifact_ok = 1
for change in changes:
    artifact = change.get("artifact") or {}
    declared_sha = str(artifact.get("sha256") or "")
    path = str(artifact.get("path") or change.get("migration_file") or "")
    if not path or declared_sha != file_sha256(path):
        artifact_ok = 0
emit("RDM_ARTIFACT_SHA_MATCH", artifact_ok)

bad_checksums = checksum_mismatches(data)
for name in bad_checksums:
    print(f"CHECKSUM_MISMATCH:{name}")
emit("RDM_CHECKSUM_MATCH", int(not bad_checksums))
PY
  contract_rc=$?
  printf '# --- contract semantics (exit=%s) ---\n' "$contract_rc"
  cat "$contract_log"

  # 负例 1：篡改 checksum（一位字符）→ 必须被检出
  python3 - "$CONTRACT" "$WORK/contract-tampered-checksum.yaml" <<'PY' > "$neg_log" 2>&1
import sys
import yaml

src, dst = sys.argv[1], sys.argv[2]
data = yaml.safe_load(open(src, encoding="utf-8"))
change = data["data_changes"][0]
declared = str(change.get("checksum") or "")
tampered = declared[:-1] + ("0" if declared[-1] != "0" else "1")
change["checksum"] = tampered
yaml.safe_dump(data, open(dst, "w", encoding="utf-8"), allow_unicode=True, sort_keys=False)
print(f"TAMPERED_CHECKSUM={tampered}")
PY
  python3 - "$WORK/contract-tampered-checksum.yaml" <<'PY' >> "$neg_log" 2>&1
import hashlib
import json
import sys
import yaml

data = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
change = data["data_changes"][0]
body = {k: v for k, v in change.items() if k != "checksum"}
expected = "sha256:" + hashlib.sha256(
    json.dumps(body, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")).hexdigest()
print(f"DECLARED={change.get('checksum')}")
print(f"RECOMPUTED={expected}")
print(f"NEG_CHECKSUM_TAMPER_DETECTED={int(str(change.get('checksum')) != expected)}")
PY

  # 负例 2：追加一条非 legacy 但指向同一 migration 的条目 → 必须被检出
  python3 - "$CONTRACT" "$WORK/contract-dup-independent.yaml" <<'PY' >> "$neg_log" 2>&1
import sys
import yaml

src, dst = sys.argv[1], sys.argv[2]
data = yaml.safe_load(open(src, encoding="utf-8"))
clone = dict(data["data_changes"][0])
clone["name"] = "site_type_enum_3256_independent"
clone["legacy_schema_dml"] = False
clone["applied_evidence"] = "data_migration_runs"
clone.pop("migration_version", None)
clone.setdefault("execution", {})
clone["execution"] = {"mode": "single", "consistency_strategy": "maintenance_window",
                      "max_expected_rows": 100, "max_duration_seconds": 60,
                      "lock_timeout_seconds": 5, "statement_timeout_seconds": 60}
data["data_changes"].append(clone)
yaml.safe_dump(data, open(dst, "w", encoding="utf-8"), allow_unicode=True, sort_keys=False)
print(f"INJECTED_STEPS={len(data['data_changes'])}")
PY
  python3 - "$WORK/contract-dup-independent.yaml" <<'PY' >> "$neg_log" 2>&1
import sys
import yaml

data = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
legacy, independent = set(), set()
for change in data.get("data_changes") or []:
    target = str(change.get("migration_file") or "")
    if not target:
        continue
    if change.get("legacy_schema_dml") is True:
        legacy.add(target)
    else:
        independent.add(target)
dupes = sorted(legacy & independent)
print(f"DUP_TARGETS={'|'.join(dupes)}")
print(f"NEG_DUP_INDEPENDENT_DETECTED={int(bool(dupes))}")
PY
  printf '# --- negative: tampered checksum / independent duplicate ---\n'
  cat "$neg_log"

  local token failed=0
  if [ "$contract_rc" != "0" ]; then
    echo "ERROR: contract semantics helper failed (rc=$contract_rc)" >&2
    failed=1
  fi
  for pair in \
    RDM_STEPS:1 RDM_REQUIRED_SET:1 RDM_LEGACY_FLAG_TRUE:1 RDM_MODE_SCHEMA_EMBEDDED:1 \
    RDM_APPLIED_EVIDENCE_SCHEMA_EMBEDDED:1 RDM_MIGRATION_VERSION_MATCH:1 \
    RDM_MIGRATION_FILE_MATCH:1 RDM_NO_INDEPENDENT_DUPLICATE:1 RDM_VERIFICATION_BLOCKING:2 \
    RDM_NULL_BRANCH:1 RDM_CONSERVATION:1 RDM_RECOVERY_REVERSE_SQL:1 \
    RDM_COMPENSATION_DEFINED:1 RDM_DISASTER_RECOVERY:1 RDM_PLACEHOLDER_FREE:1 \
    RDM_ARTIFACT_SHA_MATCH:1 RDM_CHECKSUM_MATCH:1; do
    token="${pair%%:*}"
    emit "$token" "$(tok "$contract_log" "$token")"
    expect "$token" "$(tok "$contract_log" "$token")" "${pair##*:}" || failed=1
  done
  emit RDM_NEG_CHECKSUM_TAMPER_DETECTED "$(tok "$neg_log" NEG_CHECKSUM_TAMPER_DETECTED)"
  expect RDM_NEG_CHECKSUM_TAMPER_DETECTED "$(tok "$neg_log" NEG_CHECKSUM_TAMPER_DETECTED)" 1 || failed=1
  emit RDM_NEG_DUP_INDEPENDENT_DETECTED "$(tok "$neg_log" NEG_DUP_INDEPENDENT_DETECTED)"
  expect RDM_NEG_DUP_INDEPENDENT_DETECTED "$(tok "$neg_log" NEG_DUP_INDEPENDENT_DETECTED)" 1 || failed=1

  return "$failed"
}

# ---------------------------------------------------------------------------
# r3：人工清单结构 / 预演记录（含两条伪造负例）
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local manifest_log="$WORK/r3-manifest.log" neg_log="$WORK/r3-negatives.log"
  local manifest_rc=0

  python3 - "$MANIFEST" "$PREPROD_DB" <<'PY' > "$manifest_log" 2>&1
import re
import subprocess
import sys

manifest_path, snapshot_db = sys.argv[1], sys.argv[2]
text = open(manifest_path, encoding="utf-8").read()

REQUIRED_SECTIONS = ["## 变更清单", "## 数据版本与步进", "## 数据迁移", "## 重算",
                     "## 预演", "## 回滚", "## 验证"]


def emit(token, value):
    print(f"{token}={value}")


def section(title):
    match = re.search(r"^" + re.escape(title) + r"\s*$", text, re.M)
    if not match:
        return ""
    rest = text[match.end():]
    nxt = re.search(r"^##\s+", rest, re.M)
    return rest[: nxt.start()] if nxt else rest


present = [s for s in REQUIRED_SECTIONS if re.search(r"^" + re.escape(s) + r"\s*$", text, re.M)]
emit("MAN_SECTIONS", len(present))

diff = subprocess.run(
    ["git", "diff", "--name-only", "origin/main...HEAD", "--", "backend/database/migrations/*.up.sql"],
    capture_output=True, text=True)
files = [line.strip() for line in diff.stdout.splitlines() if line.strip()]
missing = [f for f in files if f not in text and f.split("/")[-1] not in text]
for item in missing:
    print(f"MANIFEST_MISSING_FILE:{item}")
emit("MAN_MIGRATION_LISTED", int(bool(files) and not missing))

data_body = section("## 数据迁移")
data_tokens = sum(1 for token in ("影响行数", "幂等", "回滚", "验证") if token in data_body)
emit("MAN_DATA_TABLE_TOKENS", data_tokens)

version_body = section("## 数据版本与步进")
version_tokens = sum(1 for token in ("数据版本", "步进") if token in version_body)
emit("MAN_VERSION_TOKENS", version_tokens)

emit("MAN_APPLIED_EVIDENCE_SCHEMA",
     int("schema_embedded" in text and "schema_migrations" in text and "sha256" in text))
emit("MAN_NO_RUNS_REQUIRED",
     int("不要求" in text and "data_migration_runs.execution_id" in text))

emit("MAN_NULL_BRANCH_SQL", int("type IS NULL" in text))
emit("MAN_CONSERVATION_SQL",
     int("SELECT COUNT(*) FROM sites)" in text and "type IN (" in text))

rehearsal = section("## 预演")

FAKE_RE = re.compile(
    r"(affected|rows_affected|scanned|skipped|耗时|锁等待|executed_at|duration)\s*[=:：]\s*[0-9]", re.I)
OBSERVED_RE = re.compile(
    r"(schema_migrations[^\n]*20261209001|20261209001[^\n]*schema_migrations)", re.I)


def rehearsal_recorded(body, snapshot):
    if not body.strip():
        return 0
    if "pending" in body.lower() and "待补" in body:
        return 0
    if snapshot not in body:
        return 0
    checks = [
        "schema_migrations" in body,
        "20261209001" in body,
        "dirty" in body,
        re.search(r"sites[^\n]*总行数", body) is not None,
        re.search(r"direct\s*[0-9]+", body) is not None,
        re.search(r"transit\s*[0-9]+", body) is not None,
        re.search(r"未知类型[^\n]*\|\s*0\s*\|", body) is not None,
    ]
    if not all(checks):
        return 0
    if FAKE_RE.search(body):
        return 0
    return 1


emit("MAN_REHEARSAL_RECORDED", rehearsal_recorded(rehearsal, snapshot_db))
emit("MAN_REHEARSAL_DB_SNAPSHOT", int(snapshot_db in rehearsal))

emit("MAN_INVENTORY_PRESENT",
     int(re.search(r"inventory：schema_changes: \d+ / data_changes: \d+ / recalc_changes: \d+", text)
         is not None))
PY
  manifest_rc=$?
  printf '# --- manifest structure (exit=%s) ---\n' "$manifest_rc"
  cat "$manifest_log"

  # 负例 1：清空 ## 预演 → 预演记录必须判 0
  python3 - "$MANIFEST" "$WORK/manifest-empty-rehearsal.md" <<'PY' > "$neg_log" 2>&1
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
text = open(src, encoding="utf-8").read()
text = re.sub(r"^## 预演\s*$.*?(?=^## )", "## 预演\n\n", text, flags=re.S | re.M)
open(dst, "w", encoding="utf-8").write(text)
print("EMPTY_SECTION_WRITTEN=1")
PY

  # 负例 2：向预演节塞入未观测数值 → 必须被检出
  python3 - "$MANIFEST" "$WORK/manifest-fake-rehearsal.md" <<'PY' >> "$neg_log" 2>&1
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
text = open(src, encoding="utf-8").read()
text = re.sub(r"^(## 预演\s*$)", r"\1\n\n- affected=37 / 耗时=1.2s（未观测，负例注入）\n", text, flags=re.M)
open(dst, "w", encoding="utf-8").write(text)
print("FAKE_REHEARSAL_WRITTEN=1")
PY

  python3 - "$WORK/manifest-empty-rehearsal.md" "$WORK/manifest-fake-rehearsal.md" "$PREPROD_DB" <<'PY' >> "$neg_log" 2>&1
import re
import sys

empty_path, fake_path, snapshot = sys.argv[1], sys.argv[2], sys.argv[3]

FAKE_RE = re.compile(
    r"(affected|rows_affected|scanned|skipped|耗时|锁等待|executed_at|duration)\s*[=:：]\s*[0-9]", re.I)


def section(text, title):
    match = re.search(r"^" + re.escape(title) + r"\s*$", text, re.M)
    if not match:
        return ""
    rest = text[match.end():]
    nxt = re.search(r"^##\s+", rest, re.M)
    return rest[: nxt.start()] if nxt else rest


def recorded(path):
    body = section(open(path, encoding="utf-8").read(), "## 预演")
    if not body.strip():
        return 0
    if snapshot not in body:
        return 0
    if FAKE_RE.search(body):
        return 0
    return 1


print(f"EMPTY_SECTION_DETECTED={int(recorded(empty_path) == 0)}")
print(f"FAKE_REHEARSAL_DETECTED={int(recorded(fake_path) == 0)}")
PY
  printf '# --- negative: empty rehearsal / fake rehearsal numbers ---\n'
  cat "$neg_log"

  local token failed=0
  if [ "$manifest_rc" != "0" ]; then
    echo "ERROR: manifest semantics helper failed (rc=$manifest_rc)" >&2
    failed=1
  fi
  for pair in \
    MAN_SECTIONS:7 MAN_MIGRATION_LISTED:1 MAN_DATA_TABLE_TOKENS:4 MAN_VERSION_TOKENS:2 \
    MAN_APPLIED_EVIDENCE_SCHEMA:1 MAN_NO_RUNS_REQUIRED:1 MAN_NULL_BRANCH_SQL:1 \
    MAN_CONSERVATION_SQL:1 MAN_REHEARSAL_RECORDED:1 MAN_REHEARSAL_DB_SNAPSHOT:1 \
    MAN_INVENTORY_PRESENT:1; do
    token="${pair%%:*}"
    emit "$token" "$(tok "$manifest_log" "$token")"
    expect "$token" "$(tok "$manifest_log" "$token")" "${pair##*:}" || failed=1
  done
  emit MAN_NEG_EMPTY_SECTION_DETECTED "$(tok "$neg_log" EMPTY_SECTION_DETECTED)"
  expect MAN_NEG_EMPTY_SECTION_DETECTED "$(tok "$neg_log" EMPTY_SECTION_DETECTED)" 1 || failed=1
  emit MAN_NEG_FAKE_REHEARSAL_DETECTED "$(tok "$neg_log" FAKE_REHEARSAL_DETECTED)"
  expect MAN_NEG_FAKE_REHEARSAL_DETECTED "$(tok "$neg_log" FAKE_REHEARSAL_DETECTED)" 1 || failed=1

  return "$failed"
}

# ---------------------------------------------------------------------------
# r4：跨源一致性（VERSION/目录、schema_version、合同↔清单、down.sql、设计文档）
# ---------------------------------------------------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local consistency_log="$WORK/r4-consistency.log" neg_log="$WORK/r4-negatives.log"
  local neg_version_log="$WORK/r4-neg-version.log"
  local work_rel="${WORK#"$REPO_ROOT"/}"
  local consistency_rc=0

  python3 - "$VERSION_FILE" "$CONTRACT" "$MANIFEST" "$DESIGN_DOC" "$TEMPLATE_MD" "$TEMPLATE_YAML" "$DOWN_FILE" <<'PY' > "$consistency_log" 2>&1
import glob
import os
import re
import sys

import yaml

version_file, contract_path, manifest_path, design_doc, template_md, template_yaml, down_file = sys.argv[1:8]


def emit(token, value):
    print(f"{token}={value}")


version = open(version_file, encoding="utf-8").read().strip()
release_dir = os.path.dirname(contract_path)
emit("VER_DIR_MATCH", int(release_dir == f"docs/ops/releases/{version}" and os.path.isdir(release_dir)))

contract = yaml.safe_load(open(contract_path, encoding="utf-8")) or {}
migrations = sorted(glob.glob("backend/database/migrations/*.up.sql"))
numbers = [int(os.path.basename(path).split("_")[0]) for path in migrations]
max_number = max(numbers) if numbers else -1
emit("RDM_SCHEMA_VERSION_IS_MAX", int(contract.get("schema_version") == max_number))

text = open(manifest_path, encoding="utf-8").read()
changes = [c for c in (contract.get("data_changes") or []) if isinstance(c, dict)]
step_ok = 1
sha_ok = 1
for change in changes:
    name = str(change.get("name") or "")
    version_number = str(change.get("migration_version") or "")
    migration_file = str(change.get("migration_file") or "")
    artifact_sha = str((change.get("artifact") or {}).get("sha256") or "")
    if not (name in text and version_number in text and migration_file in text):
        step_ok = 0
    if not artifact_sha or artifact_sha not in text:
        sha_ok = 0
emit("MAN_CONTRACT_STEP_MATCH", step_ok)
emit("MAN_CONTRACT_SHA_MATCH", sha_ok)

emit("DOWN_FILE_PRESENT", int(os.path.isfile(down_file) and os.path.getsize(down_file) > 0))
emit("DESIGN_DOC_PRESENT", int(os.path.isfile(design_doc)))
emit("TEMPLATE_PRESENT", int(os.path.isfile(template_md) and os.path.isfile(template_yaml)))
PY
  consistency_rc=$?
  printf '# --- cross-source consistency (exit=%s) ---\n' "$consistency_rc"
  cat "$consistency_log"

  # 负例：临时副本给迁移追加一行注释 → 工件 sha 不再等于合同 → 必须检出
  cp "$DML_FILE" "$WORK/migration-tampered.sql"
  printf '\n-- tamper: verify-3306 negative case\n' >> "$WORK/migration-tampered.sql"
  python3 - "$CONTRACT" "$WORK/migration-tampered.sql" <<'PY' > "$neg_log" 2>&1
import hashlib
import sys

import yaml

contract_path, tampered = sys.argv[1], sys.argv[2]
contract = yaml.safe_load(open(contract_path, encoding="utf-8"))
change = contract["data_changes"][0]
declared = str((change.get("artifact") or {}).get("sha256") or "")
actual = hashlib.sha256(open(tampered, "rb").read()).hexdigest()
print(f"DECLARED_SHA={declared}")
print(f"TAMPERED_SHA={actual}")
print(f"NEG_MIGRATION_TAMPER_DETECTED={int(declared != actual)}")
PY
  printf '# --- negative: tampered migration bytes ---\n'
  cat "$neg_log"

  # 负例：临时 VERSION 副本改成 1.0.131 → 目录一致性判定必须为 0（不改真实 VERSION）
  printf '1.0.131\n' > "$WORK/VERSION-tampered"
  python3 - "$WORK/VERSION-tampered" "$CONTRACT" <<'PY' > "$neg_version_log" 2>&1
import os
import sys

version_path, contract_path = sys.argv[1], sys.argv[2]
version = open(version_path, encoding="utf-8").read().strip()
release_dir = os.path.dirname(contract_path)
print(f"TAMPERED_VERSION={version}")
print(f"NEG_VER_DIR_MATCH={int(release_dir == f'docs/ops/releases/{version}' and os.path.isdir(release_dir))}")
PY
  printf '# --- negative: VERSION copy = 1.0.131 (%s/VERSION-tampered) ---\n' "$work_rel"
  cat "$neg_version_log"

  local token failed=0
  if [ "$consistency_rc" != "0" ]; then
    echo "ERROR: consistency helper failed (rc=$consistency_rc)" >&2
    failed=1
  fi
  for pair in \
    VER_DIR_MATCH:1 RDM_SCHEMA_VERSION_IS_MAX:1 MAN_CONTRACT_STEP_MATCH:1 \
    MAN_CONTRACT_SHA_MATCH:1 DOWN_FILE_PRESENT:1 DESIGN_DOC_PRESENT:1 TEMPLATE_PRESENT:1; do
    token="${pair%%:*}"
    emit "$token" "$(tok "$consistency_log" "$token")"
    expect "$token" "$(tok "$consistency_log" "$token")" "${pair##*:}" || failed=1
  done
  emit NEG_MIGRATION_TAMPER_DETECTED "$(tok "$neg_log" NEG_MIGRATION_TAMPER_DETECTED)"
  expect NEG_MIGRATION_TAMPER_DETECTED "$(tok "$neg_log" NEG_MIGRATION_TAMPER_DETECTED)" 1 || failed=1

  local neg_ver_match neg_ver_detected
  neg_ver_match="$(tok "$neg_version_log" NEG_VER_DIR_MATCH)"
  neg_ver_detected=0
  [ "$neg_ver_match" = "0" ] && neg_ver_detected=1
  emit NEG_VER_DIR_MATCH "$neg_ver_match"
  expect NEG_VER_DIR_MATCH "$neg_ver_match" 0 || failed=1
  emit NEG_VER_DIR_TAMPER_DETECTED "$neg_ver_detected"
  expect NEG_VER_DIR_TAMPER_DETECTED "$neg_ver_detected" 1 || failed=1

  return "$failed"
}

# ---------------------------------------------------------------------------
# r5：预生产快照库只读 Applied Evidence + 业务验证 + 与清单记录一致性
# ---------------------------------------------------------------------------
run_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local live_log="$WORK/r5-live.log" compare_log="$WORK/r5-compare.log" detail_log="$WORK/r5-detail.log"
  local ssh_target="${VERIFY_3306_SSH_TARGET:-cadenza}"
  local live_rc=0

  # 只读查询：一条 SQL 返回全部核对项（不写任何数据）
  ssh -o ConnectTimeout=20 -o BatchMode=yes "$ssh_target" 'bash -s' > "$live_log" 2>"$WORK/r5-live.err" <<REMOTE
set -uo pipefail
container=""
for candidate in \$(docker ps --format '{{.Names}}' | grep -i postgres); do
  if docker exec "\$candidate" psql -U tuneloop_user -d ${PREPROD_DB} -Atc 'SELECT 1' >/dev/null 2>&1; then
    container="\$candidate"
    break
  fi
done
if [ -z "\$container" ]; then
  echo "ERROR: postgres container serving ${PREPROD_DB} not found"
  exit 3
fi
echo "CONTAINER=\$container"
echo "API_CONFIG_BUILD=\$(curl -s --max-time 10 http://localhost:5563/api/config | tr -d ' ' | sed -n 's/.*"build":"\([^"]*\)".*/\1/p')"
docker exec "\$container" psql -U tuneloop_user -d ${PREPROD_DB} -At -F '|' -c "
SELECT current_database(),
       (SELECT COUNT(*) FROM schema_migrations),
       (SELECT COUNT(*) FROM schema_migrations WHERE version >= 20261209001 AND NOT dirty),
       (SELECT COUNT(*) FROM schema_migrations WHERE version >= 20261209001 AND dirty),
       (SELECT COUNT(*) FROM sites),
       (SELECT COUNT(*) FROM sites WHERE type = 'direct'),
       (SELECT COUNT(*) FROM sites WHERE type = 'franchise'),
       (SELECT COUNT(*) FROM sites WHERE type = 'transit'),
       (SELECT COUNT(*) FROM sites WHERE type IS NULL OR btrim(type) = '' OR type NOT IN ('direct','franchise','transit'));
"
REMOTE
  live_rc=$?
  printf '# --- preprod snapshot read-only query via %s (exit=%s) ---\n' "$ssh_target" "$live_rc"
  cat "$live_log"
  [ -s "$WORK/r5-live.err" ] && sed -n '1,20p' "$WORK/r5-live.err"

  # 比较逻辑抽成可复用脚本：真实清单与篡改清单必须走完全相同的判定路径，
  # 否则「清单 ↔ 活库一致性」只剩正向证据（审计 Bug 1）。
  cat > "$WORK/r5-compare.py" <<'PY'
import hashlib
import re
import subprocess
import sys

live_path, manifest_path, dml_file, snapshot_db, contract_path, out_path = sys.argv[1:7]

rows = [line for line in open(live_path, encoding="utf-8").read().splitlines() if "|" in line]
values = rows[-1].split("|") if rows else []
print("LIVE_RAW=" + ("|".join(values) if values else "<none>"))

build = ""
for line in open(live_path, encoding="utf-8").read().splitlines():
    if line.startswith("API_CONFIG_BUILD="):
        build = line.split("=", 1)[1].strip()

db_snapshot = 0
sm_rows = -1
sm_applied = 0
sm_dirty = -1
total = -1
direct = franchise = transit = unknown = -1
if len(values) == 9:
    try:
        db_name = values[0].strip()
        sm_rows = int(values[1])
        sm_applied = int(values[2])
        sm_dirty = int(values[3])
        total = int(values[4])
        direct = int(values[5])
        franchise = int(values[6])
        transit = int(values[7])
        unknown = int(values[8])
        db_snapshot = int(db_name == snapshot_db)
    except ValueError:
        pass

manifest = open(manifest_path, encoding="utf-8").read()

# 清单记录的观测数值（同表结构：`| ... | 值 | ... |`）
def manifest_int(pattern):
    match = re.search(pattern, manifest)
    return int(match.group(1)) if match else -1

man_total = manifest_int(r"\|\s*`?sites`?\s*总行数\s*\|\s*([0-9]+)\s*\|")
man_direct = manifest_int(r"direct\s+([0-9]+)\s*/")
man_transit = manifest_int(r"transit\s+([0-9]+)")
man_unknown = manifest_int(r"未知类型[^\n|]*\|\s*([0-9]+)\s*\|")
man_sm_rows = manifest_int(r"`?schema_migrations`?\s*行数\s*\|\s*([0-9]+)")
man_sm_version = "20261209001" if "20261209001" in manifest else ""
man_dirty_false = 1 if re.search(r"dirty\s*\|[^|\n]*false", manifest) else 0

artifact_ok = 0
contract_sha = ""
try:
    import yaml
    contract = yaml.safe_load(open(contract_path, encoding="utf-8"))
    contract_sha = str(contract["data_changes"][0]["artifact"]["sha256"])
except Exception as exc:  # noqa: BLE001
    print(f"CONTRACT_ERROR={exc}")

head_sha = hashlib.sha256(open(dml_file, "rb").read()).hexdigest()
preprod_sha = ""
if build:
    show = subprocess.run(["git", "show", f"{build}:{dml_file}"], capture_output=True)
    if show.returncode == 0:
        preprod_sha = hashlib.sha256(show.stdout).hexdigest()

if contract_sha and contract_sha == head_sha == preprod_sha:
    artifact_ok = 1

match_live = int(
    man_total == total and man_direct == direct and man_transit == transit and
    man_unknown == unknown and man_sm_rows == sm_rows and bool(man_sm_version) and
    man_dirty_false == int(sm_dirty == 0) and db_snapshot == 1)

print(f"HEAD_SHA={head_sha}")
print(f"PREPROD_BUILD={build or '-'}")
print(f"PREPROD_SHA={preprod_sha or '-'}")
print(f"CONTRACT_SHA={contract_sha or '-'}")
print(f"MAN_TOTAL={man_total}")
print(f"MAN_DIRECT={man_direct}")
print(f"MAN_TRANSIT={man_transit}")
print(f"MAN_UNKNOWN={man_unknown}")
print(f"MAN_SM_ROWS={man_sm_rows}")

tokens = {
    "REH_DB_SNAPSHOT": db_snapshot,
    "REH_SM_APPLIED": sm_applied,
    "REH_SM_DIRTY": sm_dirty if sm_dirty >= 0 else -1,
    "REH_SM_ROWS": sm_rows if sm_rows >= 0 else -1,
    "REH_UNKNOWN": unknown if unknown >= 0 else -1,
    "REH_ENUM_SUM_EQ_TOTAL": int(total >= 0 and direct + franchise + transit == total),
    "REH_ARTIFACT_SHA_MATCH": artifact_ok,
    "MAN_REHEARSAL_MATCH_LIVE": match_live,
}
with open(out_path, "w", encoding="utf-8") as handle:
    for key, value in tokens.items():
        handle.write(f"{key}={value}\n")
PY
  python3 "$WORK/r5-compare.py" "$live_log" "$MANIFEST" "$DML_FILE" "$PREPROD_DB" "$CONTRACT" "$compare_log" > "$detail_log" 2>&1 || true
  printf '# --- live vs contract vs manifest (diagnostics) ---\n'
  [ -s "$detail_log" ] && cat "$detail_log"
  printf '# --- contract tokens (r5) ---\n'
  [ -s "$compare_log" ] && cat "$compare_log"

  # 负例：临时清单副本把 `| sites` 总行数 | 9 |` 改成 8 → 同一比较逻辑必须判 0。
  # 只改临时副本（不写库、不改真实清单），用于证明「清单 ↔ 活库一致性」可判红。
  local neg_compare_log="$WORK/r5-neg-tampered-compare.log" neg_detail_log="$WORK/r5-neg-tampered-detail.log"
  local neg_manifest="$WORK/manifest-total-8.md"
  python3 - "$MANIFEST" "$neg_manifest" <<'PY' > "$WORK/r5-neg-tamper.log" 2>&1
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
text = open(src, encoding="utf-8").read()
tampered, count = re.subn(
    r"(\|\s*`?sites`?\s*总行数\s*\|\s*)[0-9]+(\s*\|)", r"\g<1>8\g<2>", text, count=1)
if count != 1:
    raise SystemExit("manifest `sites` total row not found (count=0)")
open(dst, "w", encoding="utf-8").write(tampered)
print(f"TAMPERED_TOTAL_ROW_REPLACEMENTS={count}")
PY
  python3 "$WORK/r5-compare.py" "$live_log" "$neg_manifest" "$DML_FILE" "$PREPROD_DB" "$CONTRACT" "$neg_compare_log" > "$neg_detail_log" 2>&1 || true
  printf '# --- negative: tampered manifest (`sites` total row 9 -> 8, %s) ---\n' "${WORK#"$REPO_ROOT"/}/manifest-total-8.md"
  [ -s "$WORK/r5-neg-tamper.log" ] && cat "$WORK/r5-neg-tamper.log"
  [ -s "$neg_detail_log" ] && cat "$neg_detail_log"

  local token failed=0
  for pair in \
    REH_DB_SNAPSHOT:1 REH_SM_APPLIED:1 REH_SM_DIRTY:0 REH_SM_ROWS:1 REH_UNKNOWN:0 \
    REH_ENUM_SUM_EQ_TOTAL:1 REH_ARTIFACT_SHA_MATCH:1 MAN_REHEARSAL_MATCH_LIVE:1; do
    token="${pair%%:*}"
    emit "$token" "$(tok "$compare_log" "$token")"
    expect "$token" "$(tok "$compare_log" "$token")" "${pair##*:}" || failed=1
  done

  # 负例汇总用独立 token 名：`MAN_REHEARSAL_MATCH_LIVE=0` 若原样落进产物，
  # 合同对账会把它当成正向 token 的取值（VALUE_MISMATCH），故改名记录。
  local neg_real_match neg_neg_match neg_tamper_detected
  neg_real_match="$(tok "$compare_log" MAN_REHEARSAL_MATCH_LIVE)"
  neg_neg_match="$(tok "$neg_compare_log" MAN_REHEARSAL_MATCH_LIVE)"
  neg_tamper_detected=0
  [ "$neg_neg_match" = "0" ] && neg_tamper_detected=1
  emit NEG_REAL_MANIFEST_MATCH_LIVE "$neg_real_match"
  expect NEG_REAL_MANIFEST_MATCH_LIVE "$neg_real_match" 1 || failed=1
  emit NEG_TAMPERED_MANIFEST_MATCH_LIVE "$neg_neg_match"
  expect NEG_TAMPERED_MANIFEST_MATCH_LIVE "$neg_neg_match" 0 || failed=1
  emit NEG_TAMPERED_MANIFEST_DETECTED "$neg_tamper_detected"
  expect NEG_TAMPERED_MANIFEST_DETECTED "$neg_tamper_detected" 1 || failed=1

  [ "$live_rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# main：先落盘 artifact 本体（含 provenance），再按合同对账追加 RESULT 行。
# ---------------------------------------------------------------------------
artifact_for() {
  case "$1" in
    r1) printf 'docs/evidence/%s/R1-gate.txt\n' "$ISSUE" ;;
    r2) printf 'docs/evidence/%s/R2-contract.txt\n' "$ISSUE" ;;
    r3) printf 'docs/evidence/%s/R3-manifest.txt\n' "$ISSUE" ;;
    r4) printf 'docs/evidence/%s/R4-consistency.txt\n' "$ISSUE" ;;
    r5) printf 'docs/evidence/%s/R5-preprod.txt\n' "$ISSUE" ;;
  esac
}

FAILED=0
for mode in "${MODES[@]}"; do
  OUT="$(artifact_for "$mode")"
  BODY="$WORK/body-$mode.txt"

  case "$mode" in
    r1) run_r1 > "$BODY" 2>&1 ;;
    r2) run_r2 > "$BODY" 2>&1 ;;
    r3) run_r3 > "$BODY" 2>&1 ;;
    r4) run_r4 > "$BODY" 2>&1 ;;
    r5) run_r5 > "$BODY" 2>&1 ;;
  esac
  BODY_RC=$?
  cat "$BODY" > "$OUT"

  if [ "$BODY_RC" != "0" ]; then
    echo "MODE_FAILED=$mode rc=$BODY_RC" >&2
    verify_lib_result fail >> "$OUT"
    FAILED=1
  else
    verify_lib_finish "$ISSUE" >> "$OUT" || FAILED=1
  fi
  echo "ARTIFACT:$OUT" >&2
done

exit "$FAILED"
