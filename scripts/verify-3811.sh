#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3811.sh — evidence runner for #3811
#   r1  docs/evidence/3811/R1-audit-fixture.txt
#       read-only audit script fixture positive/negative cases + no write SQL
#   r2  docs/evidence/3811/R2-runbook-contract.txt
#       cleanup runbook auth gate / precise SQL / receipts static contract
#   r3  docs/evidence/3811/R3-precheck-live.txt
#       prerelease read-only live audit via ssh cadenza
#   all  generate r1..r3 in order and reconcile RESULT lines
#
# Usage: bash scripts/verify-3811.sh <r1|r2|r3|all> [row ...]
# Contract tokens are owned by docs/evidence/3811/plan.md (verify-lib, #3046).
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3); shift ;;
    *)
      echo "usage: bash scripts/verify-3811.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3811.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3811
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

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

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

AUDIT="$REPO/scripts/audit-cleanup-3811.sh"
DOC="$REPO/docs/ops/cleanup-3811-preprod.md"

TARGET_MERCHANT="03bbbf3f-1670-4a27-9952-434e67337d69"
TARGET_TENANT="435f0c60-25d5-4428-af43-af97c5b15c13"
TARGET_ORG="435f0c60-25d5-4428-af43-af97c5b15c13"
TARGET_LOCAL_USER_ID="3332ac1f-0f8d-4a38-87f3-7ae695833010"
TARGET_IAM_SUB="22bfb6d9-9365-46bd-9660-c036f229ce0e"
TARGET_EMAIL="linwx1978@163.com"
TARGET_LOCAL_MM_ID="874c1c6a-238f-426e-96ac-ce62a47b7a00"
TARGET_IAM_REL_ID="49b75fed-0484-421a-845e-52ae5185a798"

LOCAL_DELETE_EXACT="DELETE FROM merchant_members WHERE id = '${TARGET_LOCAL_MM_ID}' AND merchant_id = '${TARGET_MERCHANT}' AND tenant_id = '${TARGET_TENANT}' AND user_id = '${TARGET_IAM_SUB}' AND role = 'merchant_admin' AND status = 'active';"
IAM_DELETE_EXACT="DELETE FROM user_org_relations WHERE id = '${TARGET_IAM_REL_ID}' AND user_id = '${TARGET_IAM_SUB}' AND org_id = '${TARGET_ORG}' AND lower(role) = 'admin' AND is_active = true;"

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

tok() { # tok <tokens-file> <NAME> -> value or "-"
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  if [ -n "$v" ]; then printf '%s\n' "$v"; else printf '%s\n' "-"; fi
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  info "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-audit-fixture.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-runbook-contract.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-precheck-live.txt" ;;
  esac
}

write_sql_count() { # count lines containing SQL write keywords
  local file="$1" n
  n="$(grep -Eic '(^|[^A-Za-z_])(DELETE|INSERT|UPDATE|DROP|TRUNCATE|ALTER)([^A-Za-z_]|$)' "$file" 2>/dev/null || true)"
  [ -n "$n" ] || n=0
  printf '%s\n' "$n"
}

write_other_iAM_relations() { # print 5 non-target IAM relations for the target user
  local i
  for i in 1 2 3 4 5; do
    printf 'IAM|other-rel-%s|%s|cardansa-org-%s|STAFF|[]|true\n' "$i" "$TARGET_IAM_SUB" "$i"
  done
}

has_tx_around() { # has_tx_around <exact delete line> <doc>
  local pattern="$1" doc="$2" ln
  ln="$(grep -nF -- "$pattern" "$doc" | head -1 | cut -d: -f1)"
  [ -n "$ln" ] || return 1
  awk -v l="$ln" '
    NR >= l - 12 && NR < l && $0 == "BEGIN;" { pre = 1 }
    NR > l && NR <= l + 20 && $0 == "COMMIT;" { post = 1 }
    NR > l && NR <= l + 20 && $0 ~ /ROLLBACK/ { rb = 1 }
    END { exit !(pre && post && rb) }
  ' "$doc"
}

run_row() {
  local row="$1"
  case "$row" in
    r1)
      local failed=0
      local pre_fix="$WORK/pre.fixture" clean_fix="$WORK/clean.fixture"
      local extra_fix="$WORK/extra.fixture" missing_fix="$WORK/missing-user.fixture"

      {
        printf 'LOCAL|%s|%s|%s|%s|merchant_admin|active\n' "$TARGET_LOCAL_MM_ID" "$TARGET_MERCHANT" "$TARGET_TENANT" "$TARGET_IAM_SUB"
        printf 'IAM|%s|%s|%s|ADMIN||true\n' "$TARGET_IAM_REL_ID" "$TARGET_IAM_SUB" "$TARGET_ORG"
        write_other_iAM_relations
        printf 'USER|%s|%s|%s|active\n' "$TARGET_LOCAL_USER_ID" "$TARGET_IAM_SUB" "$TARGET_EMAIL"
      } > "$pre_fix"

      {
        write_other_iAM_relations
        printf 'USER|%s|%s|%s|active\n' "$TARGET_LOCAL_USER_ID" "$TARGET_IAM_SUB" "$TARGET_EMAIL"
      } > "$clean_fix"

      {
        printf 'LOCAL|extra-local-3811|%s|%s|%s|merchant_admin|active\n' "$TARGET_MERCHANT" "$TARGET_TENANT" "$TARGET_IAM_SUB"
        printf 'IAM|extra-rel-3811|%s|%s|ADMIN|[]|true\n' "$TARGET_IAM_SUB" "$TARGET_ORG"
        write_other_iAM_relations
        printf 'USER|%s|%s|%s|active\n' "$TARGET_LOCAL_USER_ID" "$TARGET_IAM_SUB" "$TARGET_EMAIL"
      } > "$extra_fix"

      {
        write_other_iAM_relations
      } > "$missing_fix"

      local pre_out="$WORK/r1-pre.out" pre_rc=0
      bash "$AUDIT" --fixture "$pre_fix" > "$pre_out" 2> "$WORK/r1-pre.err" || pre_rc=$?
      info "r1 pre_fixture_exit=$pre_rc"
      local v
      v="$(tok "$pre_out" AUDIT_TARGET_LOCAL_MATCH)"
      emit FIX_PRE_LOCAL_TARGET "$v"; expect FIX_PRE_LOCAL_TARGET "$v" 1 || failed=1
      v="$(tok "$pre_out" AUDIT_TARGET_IAM_MATCH)"
      emit FIX_PRE_IAM "$v"; expect FIX_PRE_IAM "$v" 1 || failed=1
      v="$(tok "$pre_out" AUDIT_IAM_OTHER_REL_ROWS)"
      emit FIX_PRE_OTHER_REL "$v"; expect FIX_PRE_OTHER_REL "$v" 5 || failed=1
      v="$(tok "$pre_out" AUDIT_LOCAL_USER_MATCH)"
      emit FIX_PRE_LOCAL_USER "$v"; expect FIX_PRE_LOCAL_USER "$v" 1 || failed=1
      v="$(tok "$pre_out" AUDIT_DB_WRITES)"
      emit FIX_DB_WRITES "$v"; expect FIX_DB_WRITES "$v" 0 || failed=1
      [ "$pre_rc" -eq 0 ] || failed=1

      local pre_clean_rc=0
      bash "$AUDIT" --fixture "$pre_fix" --expect-clean > "$WORK/r1-pre-clean.out" 2>&1 || pre_clean_rc=$?
      v=0; [ "$pre_clean_rc" -ne 0 ] && v=1
      info "r1 pre_fixture_expect_clean_exit=$pre_clean_rc detected=$v"
      emit FIX_PRE_EXPECT_CLEAN_EXIT "$v"; expect FIX_PRE_EXPECT_CLEAN_EXIT "$v" 1 || failed=1

      local clean_out="$WORK/r1-clean.out" clean_rc=0
      bash "$AUDIT" --fixture "$clean_fix" --expect-clean > "$clean_out" 2>&1 || clean_rc=$?
      info "r1 clean_fixture_expect_clean_exit=$clean_rc"
      v="$(tok "$clean_out" AUDIT_TARGET_LOCAL_ROWS)"
      emit FIX_CLEAN_LOCAL "$v"; expect FIX_CLEAN_LOCAL "$v" 0 || failed=1
      v="$(tok "$clean_out" AUDIT_TARGET_IAM_ROWS)"
      emit FIX_CLEAN_IAM "$v"; expect FIX_CLEAN_IAM "$v" 0 || failed=1
      v="$(tok "$clean_out" AUDIT_EXTRA_QA_ROWS)"
      emit FIX_CLEAN_EXTRA "$v"; expect FIX_CLEAN_EXTRA "$v" 0 || failed=1
      v=0; [ "$clean_rc" -ne 0 ] && v=1
      emit FIX_CLEAN_EXPECT_CLEAN_EXIT "$v"; expect FIX_CLEAN_EXPECT_CLEAN_EXIT "$v" 0 || failed=1

      local extra_rc=0
      bash "$AUDIT" --fixture "$extra_fix" > "$WORK/r1-extra.out" 2>&1 || extra_rc=$?
      v=0; [ "$extra_rc" -ne 0 ] && v=1
      info "r1 extra_qa_fixture_exit=$extra_rc detected=$v"
      emit FIX_EXTRA_DETECTED "$v"; expect FIX_EXTRA_DETECTED "$v" 1 || failed=1

      local missing_rc=0
      bash "$AUDIT" --fixture "$missing_fix" > "$WORK/r1-missing.out" 2>&1 || missing_rc=$?
      v=0; [ "$missing_rc" -ne 0 ] && v=1
      info "r1 missing_user_fixture_exit=$missing_rc failed=$v"
      emit FIX_MISSING_USER_FAIL "$v"; expect FIX_MISSING_USER_FAIL "$v" 1 || failed=1

      local ws
      ws="$(write_sql_count "$AUDIT")"
      info "r1 audit_script_write_sql_lines=$ws"
      emit FIX_SCRIPT_WRITE_SQL "$ws"; expect FIX_SCRIPT_WRITE_SQL "$ws" 0 || failed=1

      local cmd_exit=0; [ "$failed" -eq 0 ] || cmd_exit=1
      emit R1_CMD_EXIT "$cmd_exit"; expect R1_CMD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r2)
      local failed=0 v=0

      if grep -qF 'OWNER_APPROVED_CLEANUP_3811=1' "$DOC" && \
         grep -qF 'Owner' "$DOC" && grep -qF '明确书面授权' "$DOC" && \
         grep -qF '授权门' "$DOC"; then v=1; fi
      emit DOC_AUTH_GATE "$v"; expect DOC_AUTH_GATE "$v" 1 || failed=1

      v=0
      if grep -qF 'tuneloop_pre_snapshot' "$DOC" && grep -qF 'tuneloop_user' "$DOC"; then v=1; fi
      emit DOC_LOCAL_DB "$v"; expect DOC_LOCAL_DB "$v" 1 || failed=1

      v=0
      if grep -qF 'beaconiam_pre_snapshot' "$DOC" && grep -qF 'beaconiam_user' "$DOC"; then v=1; fi
      emit DOC_IAM_DB "$v"; expect DOC_IAM_DB "$v" 1 || failed=1

      v=0; grep -qF "$LOCAL_DELETE_EXACT" "$DOC" && v=1
      emit DOC_LOCAL_SQL_PRECISE "$v"; expect DOC_LOCAL_SQL_PRECISE "$v" 1 || failed=1

      v=0; grep -qF "$IAM_DELETE_EXACT" "$DOC" && v=1
      emit DOC_IAM_SQL_PRECISE "$v"; expect DOC_IAM_SQL_PRECISE "$v" 1 || failed=1

      v=0; has_tx_around "$LOCAL_DELETE_EXACT" "$DOC" && v=1
      emit DOC_LOCAL_TX "$v"; expect DOC_LOCAL_TX "$v" 1 || failed=1

      v=0; has_tx_around "$IAM_DELETE_EXACT" "$DOC" && v=1
      emit DOC_IAM_TX "$v"; expect DOC_IAM_TX "$v" 1 || failed=1

      v=0
      if grep -qF '清理前只读快照' "$DOC" && grep -qF '清理后核对' "$DOC" && \
         grep -qF 'SELECT * FROM merchant_members' "$DOC" && grep -qF 'SELECT * FROM user_org_relations' "$DOC"; then v=1; fi
      emit DOC_PRE_POST_SELECT "$v"; expect DOC_PRE_POST_SELECT "$v" 1 || failed=1

      v=0
      if grep -qF '回滚' "$DOC" && grep -qF 'INSERT INTO merchant_members' "$DOC" && \
         grep -qF 'INSERT INTO user_org_relations' "$DOC"; then v=1; fi
      emit DOC_ROLLBACK "$v"; expect DOC_ROLLBACK "$v" 1 || failed=1

      v=0
      if grep -qF '授权引用' "$DOC" && grep -qF '执行时间' "$DOC" && \
         grep -qF '影响行数' "$DOC" && grep -qF '前后 SELECT' "$DOC" && \
         grep -qF '清理后核对' "$DOC"; then v=1; fi
      emit DOC_RECEIPT "$v"; expect DOC_RECEIPT "$v" 1 || failed=1

      v=0
      if grep -qF 'UI 核对' "$DOC" && grep -qF "$TARGET_EMAIL" "$DOC" && \
         grep -qF '成员' "$DOC"; then v=1; fi
      emit DOC_UI_CHECK "$v"; expect DOC_UI_CHECK "$v" 1 || failed=1

      local broad
      broad="$(awk -v local_id="$TARGET_LOCAL_MM_ID" -v iam_id="$TARGET_IAM_REL_ID" '
        /^[[:space:]]*DELETE[[:space:]]+FROM/ {
          if (index($0, local_id) == 0 && index($0, iam_id) == 0) n++
        }
        END { print n + 0 }
      ' "$DOC")"
      info "r2 broad_delete_lines=$broad"
      emit DOC_BROAD_DELETE "$broad"; expect DOC_BROAD_DELETE "$broad" 0 || failed=1

      local cmd_exit=0; [ "$failed" -eq 0 ] || cmd_exit=1
      emit R2_CMD_EXIT "$cmd_exit"; expect R2_CMD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r3)
      local failed=0 v live_out="$WORK/r3-live.out" live_rc=0
      bash "$AUDIT" --live > "$live_out" 2> "$WORK/r3-live.err" || live_rc=$?
      info "r3 live_audit_exit=$live_rc"
      if [ "$live_rc" -ne 0 ]; then
        sed -n '1,20p' "$WORK/r3-live.err" | sed 's/^/# live-err: /'
      fi

      # Pre-clean target counts recorded inline in the artifact (extra
      # comment lines only; the Evidence Contract rows/tokens stay frozen).
      local local_rows local_match iam_rows iam_match other_rels
      local_rows="$(tok "$live_out" AUDIT_TARGET_LOCAL_ROWS)"
      local_match="$(tok "$live_out" AUDIT_TARGET_LOCAL_MATCH)"
      iam_rows="$(tok "$live_out" AUDIT_TARGET_IAM_ROWS)"
      iam_match="$(tok "$live_out" AUDIT_TARGET_IAM_MATCH)"
      other_rels="$(tok "$live_out" AUDIT_IAM_OTHER_REL_ROWS)"
      info "r3 precheck_counts AUDIT_TARGET_LOCAL_ROWS=$local_rows AUDIT_TARGET_LOCAL_MATCH=$local_match AUDIT_TARGET_IAM_ROWS=$iam_rows AUDIT_TARGET_IAM_MATCH=$iam_match AUDIT_IAM_OTHER_REL_ROWS=$other_rels"

      v=0; grep -qx 'AUDIT_MODE=live' "$live_out" && v=1
      emit LIVE_MODE "$v"; expect LIVE_MODE "$v" 1 || failed=1

      expect PRECHECK_LOCAL_TARGET_ROWS "$local_rows" 1 || failed=1
      expect PRECHECK_LOCAL_TARGET_MATCH "$local_match" 1 || failed=1
      expect PRECHECK_IAM_TARGET_ROWS "$iam_rows" 1 || failed=1
      expect PRECHECK_IAM_TARGET_MATCH "$iam_match" 1 || failed=1
      expect PRECHECK_IAM_OTHER_REL_ROWS "$other_rels" 5 || failed=1

      local ws ro=0
      ws="$(write_sql_count "$AUDIT")"
      if grep -qF 'SET default_transaction_read_only = on' "$AUDIT" && [ "$ws" = "0" ]; then ro=1; fi
      info "r3 audit_readonly_session=$ro write_sql_lines=$ws"
      emit LIVE_READONLY_SQL "$ro"; expect LIVE_READONLY_SQL "$ro" 1 || failed=1

      v="$(tok "$live_out" AUDIT_DB_WRITES)"
      emit LIVE_DB_WRITES "$v"; expect LIVE_DB_WRITES "$v" 0 || failed=1
      v="$(tok "$live_out" AUDIT_EXTRA_QA_ROWS)"
      emit LIVE_EXTRA_QA_ROWS "$v"; expect LIVE_EXTRA_QA_ROWS "$v" 0 || failed=1
      v="$(tok "$live_out" AUDIT_LOCAL_USER_MATCH)"
      emit LIVE_TARGET_LOCAL_USER "$v"; expect LIVE_TARGET_LOCAL_USER "$v" 1 || failed=1

      v=0; [ "$live_rc" -eq 0 ] || v=1
      emit LIVE_AUDIT_EXIT "$v"; expect LIVE_AUDIT_EXIT "$v" 0 || failed=1

      local cmd_exit=0; [ "$failed" -eq 0 ] || cmd_exit=1
      emit R3_CMD_EXIT "$cmd_exit"; expect R3_CMD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: |CHECK:)' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3; do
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
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^(CHECK:.*MISMATCH)' "$body" >&2 || true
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
