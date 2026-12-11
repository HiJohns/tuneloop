#!/usr/bin/env bash
# =============================================================================
# verify-3320.sh — evidence runner for #3320
#   （两阶段注册 form_data.address → user_addresses 存量回填工具）
#
# Usage:
#   bash scripts/verify-3320.sh r1   # 只读盘点分类（一次性 PG）
#   bash scripts/verify-3320.sh r2   # --apply 落库 / 字段 / 默认标记 / 审计
#   bash scripts/verify-3320.sh r3   # 幂等重跑
#   bash scripts/verify-3320.sh r4   # 写入闸门 + 只读 SQL 形状 + 回滚 SQL
#   bash scripts/verify-3320.sh r5   # 与 backend/handlers/user_address.go 口径 parity + runbook
#   bash scripts/verify-3320.sh r1 r2 r3 r4 r5
#
# Tokens are emitted through scripts/verify-lib.sh, so the plan's
# `## Evidence Contract` stays the single source of token names/values (#3046).
# r1–r4 delegate the PostgreSQL fixture to
# scripts/tests/test_backfill_registration_address_3320.sh (same fixture, one owner).
# r5 is static (repo sources + `--sql apply`); it never touches a database.
#
# Evidence order (plan §Evidence Contract): r1 → r2 → r3 → r4 → r5, then R6/R7/R8
# are produced by the tool itself against the real dev / pre-release / production
# databases. A first pass with sibling artifacts missing makes verify_lib_finish
# report FAIL by design; re-running in the same order turns every artifact PASS.
# =============================================================================
set -uo pipefail

ISSUE=3320
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2
TOOL="$SCRIPT_DIR/backfill-registration-address.sh"
TEST="$SCRIPT_DIR/tests/test_backfill_registration_address_3320.sh"
GO_AUTHORITY="backend/handlers/user_address.go"
OPS_DOC="docs/ops/registration-address-backfill.md"
# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

WORK_BASE="${WORK_BASE:-$REPO_ROOT/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-5]) ROWS+=("$1"); shift ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5> ..." >&2; exit 2 ;;
  esac
done
[ "${#ROWS[@]}" -gt 0 ] || { echo "usage: $0 <r1|r2|r3|r4|r5> ..." >&2; exit 2; }

# ---------------------------------------------------------------------------
# Token plumbing: the fixture test owns the assertions, this runner re-emits
# them as contract tokens (exactly the same numbers, never hand-typed).
# ---------------------------------------------------------------------------
EMIT_FAILED=0
carry() { # <output-file> <token>... — re-emit integer tokens from the fixture log
  local out="$1"; shift
  local name value
  for name in "$@"; do
    value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$out" 2>/dev/null \
      | grep -oE "${name}=[0-9]+" | head -n 1 | cut -d= -f2-)"
    if [ -z "$value" ]; then
      echo "MISSING_TOKEN:$name (see fixture log)"
      EMIT_FAILED=1
      continue
    fi
    verify_lib_emit "$name=$value" || EMIT_FAILED=1
  done
}

run_fixture_row() { # <row> -> fixture log path on stdout
  local row="$1" log="$WORK/fixture-$row.txt"
  if ! bash "$TEST" "$row" > "$log" 2>&1; then
    echo "FIXTURE_FAILED:$row" >&2
    sed -n '1,60p' "$log" >&2
    EMIT_FAILED=1
  fi
  printf '%s\n' "$log"
}

r1() {
  local log
  log="$(run_fixture_row r1)"
  verify_lib_provenance "$ISSUE"
  carry "$log" INV_CANDIDATE_SESSIONS INV_CANDIDATE_USERS INV_COLLAPSED \
    INV_SKIPPED_HAS_ADDRESS INV_SKIPPED_NO_ADDRESS INV_SKIPPED_INCOMPLETE_ADDRESS \
    INV_SKIPPED_INCOMPLETE_CONTACT INV_SKIPPED_NO_LOCAL_USER INV_NOT_COMPLETED \
    INV_DB_WRITES INV_RAW_PHONE_LEAK INV_SAMPLE_ROWS
}

r2() {
  local log
  log="$(run_fixture_row r2)"
  verify_lib_provenance "$ISSUE"
  carry "$log" APPLY_INSERTED APPLY_DEFAULT_TRUE APPLY_FIELDS_MATCH \
    APPLY_EXISTING_UNCHANGED APPLY_AUDIT_ROWS APPLY_BATCH_ID_PRESENT APPLY_DB_WRITES
}

r3() {
  local log
  log="$(run_fixture_row r3)"
  verify_lib_provenance "$ISSUE"
  carry "$log" RERUN_INSERTED RERUN_TOTAL_ADDR_ROWS RERUN_DEFAULT_COUNT \
    RERUN_AUDIT_ROWS RERUN_DB_WRITES
}

r4() {
  local log
  log="$(run_fixture_row r4)"
  verify_lib_provenance "$ISSUE"
  carry "$log" GATE_UNAUTHORIZED_APPLY GATE_CONFIRM_MISMATCH \
    GATE_PRODUCTION_REQUIRES_ALLOW GATE_ASSERT_ZERO_FAILS \
    READONLY_SQL SQL_HAS_ROLLBACK GATE_DB_WRITES
}

# ---------------------------------------------------------------------------
# r5: parity with the business authority + runbook completeness (static)
# ---------------------------------------------------------------------------
go_required_set() { # -> comma separated JSON field names in declaration order
  grep -oE '^[[:space:]]*\{"[a-z_]+", func\(r addressWriteRequest\) string' "$GO_AUTHORITY" \
    | grep -oE '"[a-z_]+"' | tr -d '"' | paste -sd, -
}

go_dedupe_key() {
  grep -oE '"user_id = \? AND recipient_name = \? AND phone = \? AND detail = \?"' "$GO_AUTHORITY" \
    | head -n 1 | sed 's/"//g; s/ = ?//g; s/ AND /,/g'
}

sql_header() { # <key> -> value of the apply SQL header line
  bash "$TOOL" --sql apply | sed -n "s/^-- ${1}: //p" | head -n 1
}

r5() {
  local go_req sql_req go_ded sql_ded doc_tokens hit default_rule
  verify_lib_provenance "$ISSUE"

  go_req="$(go_required_set)"
  sql_req="$(sql_header required_fields | tr -d ' ')"
  if [ -n "$go_req" ] && [ "$go_req" = "$sql_req" ]; then
    verify_lib_emit PARITY_REQUIRED_SET=1
  else
    echo "PARITY_DRIFT:required_set go=[$go_req] sql=[$sql_req]"
    verify_lib_emit PARITY_REQUIRED_SET=0
  fi

  go_ded="$(go_dedupe_key)"
  sql_ded="$(sql_header dedupe_key | tr -d ' ')"
  if [ -n "$go_ded" ] && [ "$go_ded" = "$sql_ded" ]; then
    verify_lib_emit PARITY_DEDUPE_KEY=1
  else
    echo "PARITY_DRIFT:dedupe_key go=[$go_ded] sql=[$sql_ded]"
    verify_lib_emit PARITY_DEDUPE_KEY=0
  fi

  # Default rule: Go resets the previous default when a new default is created;
  # the tool only marks a row default when the user has none and never rewrites
  # an existing row.
  default_rule=0
  if grep -q 'Update("is_default", false)' "$GO_AUTHORITY" \
     && bash "$TOOL" --sql apply | grep -q 'NOT EXISTS (SELECT 1 FROM user_addresses a0 WHERE a0.user_id = c.user_id)' \
     && ! bash "$TOOL" --sql apply | grep -qE '^UPDATE user_addresses'; then
    default_rule=1
  fi
  verify_lib_emit "PARITY_DEFAULT_RULE=$default_rule"

  doc_tokens=0
  local marker
  for marker in '## 1. Owner 授权' '## 2. 三环境只读盘点' '## 3. 预生产验证' \
                '## 4. 回填执行' '## 5. 回滚' '## 6. 验收回执'; do
    if grep -qxF "$marker" "$OPS_DOC" 2>/dev/null; then
      doc_tokens=$((doc_tokens + 1))
    else
      echo "OPS_DOC_MISSING:$marker"
    fi
  done
  verify_lib_emit "OPS_DOC_TOKENS=$doc_tokens"
}

FAILED_ANY=0
for row in "${ROWS[@]}"; do
  FAILED_ANY=0
  EMIT_FAILED=0
  "$row"
  if [ "$EMIT_FAILED" != "0" ]; then
    FAILED_ANY=1
  fi
  if ! verify_lib_finish "$ISSUE"; then
    FAILED_ANY=1
  fi
done

exit "$FAILED_ANY"
