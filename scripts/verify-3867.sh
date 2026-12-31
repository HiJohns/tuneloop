#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3867.sh — evidence runner for #3867
#   gate-wave tuneloop-backend/handlers failure: duplicate migration version
#   20261230002 (#3817 vs #3827) → move #3817 migration to 20261230003
#
# 用法：bash scripts/verify-3867.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3867/R1-migration-version.txt
#       static: migration files moved, db.go artifacts updated, verify-3817.sh
#       synced, #3827 intact, directory duplicate-version scan = 0
#   r2  docs/evidence/3867/R2-migration-source-unique.txt
#       go test ./database -run '^TestMigrationVersionsUnique3299$' (iofs path)
#   r3  docs/evidence/3867/R3-handlers-prepare.txt
#       go test ./handlers -run '^TestDatabaseIsolation$' (TestMain prepare path)
#   all sequential r1..r3 with unified reconciliation
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3867/plan.md）。
#   * 重命令（go test）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3867.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3867.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3867
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }
mkdir -p "$WORK/tmp"

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

expect() {
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-migration-version.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-migration-source-unique.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-handlers-prepare.txt" ;;
  esac
}

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

run_go_locked() { # run_go_locked <log> <shell-command>
  local log="$1" cmd="$2"
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- bash -c "$cmd" > "$log" 2>&1
  else
    bash -c "$cmd" > "$log" 2>&1
  fi
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      local up="backend/database/migrations/20261230003_settlement_receiver_auth.up.sql"
      local down="backend/database/migrations/20261230003_settlement_receiver_auth.down.sql"
      local old_up="backend/database/migrations/20261230002_settlement_receiver_auth.up.sql"
      local old_down="backend/database/migrations/20261230002_settlement_receiver_auth.down.sql"
      local pair_exit=1
      if [ -s "$up" ] && [ -s "$down" ]; then pair_exit=0; fi
      local up_table=0 up_cols=0 down_drops=0
      if grep -q 'CREATE TABLE IF NOT EXISTS settlement_receiver_auths' "$up" 2>/dev/null; then up_table=1; fi
      if grep -q 'receiver_name' "$up" 2>/dev/null && grep -q 'receiver_account_masked' "$up" 2>/dev/null; then up_cols=1; fi
      if grep -q 'DROP TABLE IF EXISTS settlement_receiver_auths' "$down" 2>/dev/null \
         && grep -q 'DROP COLUMN IF EXISTS receiver_name' "$down" 2>/dev/null \
         && grep -q 'DROP COLUMN IF EXISTS receiver_account_masked' "$down" 2>/dev/null; then down_drops=1; fi
      local old_files_absent=1
      if [ -e "$old_up" ] || [ -e "$old_down" ]; then old_files_absent=0; fi

      local db_artifacts_new=1 db_artifacts_old_absent=1
      grep -q '{20261230003, "settlement_receiver_auths"' backend/database/db.go 2>/dev/null || db_artifacts_new=0
      grep -q '{20261230003, "merchant_settlement_configs", "receiver_name"' backend/database/db.go 2>/dev/null || db_artifacts_new=0
      grep -q '{20261230003, "merchant_settlement_configs", "receiver_account_masked"' backend/database/db.go 2>/dev/null || db_artifacts_new=0
      if grep -q '{20261230002, "settlement_receiver_auths"' backend/database/db.go 2>/dev/null \
         || grep -q '{20261230002, "merchant_settlement_configs", "receiver_name"' backend/database/db.go 2>/dev/null \
         || grep -q '{20261230002, "merchant_settlement_configs", "receiver_account_masked"' backend/database/db.go 2>/dev/null; then
        db_artifacts_old_absent=0
      fi

      local verify3817=1
      grep -q '20261230003_settlement_receiver_auth.up.sql' scripts/verify-3817.sh 2>/dev/null || verify3817=0
      grep -q '20261230003_settlement_receiver_auth.down.sql' scripts/verify-3817.sh 2>/dev/null || verify3817=0
      grep -q '{20261230003, "settlement_receiver_auths"' scripts/verify-3817.sh 2>/dev/null || verify3817=0
      grep -q '{20261230003, "merchant_settlement_configs", "receiver_name"' scripts/verify-3817.sh 2>/dev/null || verify3817=0
      grep -q '{20261230003, "merchant_settlement_configs", "receiver_account_masked"' scripts/verify-3817.sh 2>/dev/null || verify3817=0
      if grep -q '20261230002_settlement_receiver_auth' scripts/verify-3817.sh 2>/dev/null; then verify3817=0; fi

      local intact3827=1
      [ -s backend/database/migrations/20261230002_identity_media_purge_3827.up.sql ] || intact3827=0
      [ -s backend/database/migrations/20261230002_identity_media_purge_3827.down.sql ] || intact3827=0
      grep -q '{20261230002, "identity_media_purge_tasks"' backend/database/db.go 2>/dev/null || intact3827=0
      grep -q '{20261230002, "media_assets", "content_sha256"' backend/database/db.go 2>/dev/null || intact3827=0

      # Count duplicate (version, direction) keys and versions with >2 direction files.
      local dup_count=0
      declare -A dir_seen=()
      declare -A ver_files=()
      local f base ver dir key
      for f in backend/database/migrations/*.sql; do
        [ -e "$f" ] || continue
        base="$(basename "$f")"
        if [[ "$base" =~ ^([0-9]+)_(.+)\.(up|down)\.sql$ ]]; then
          ver="${BASH_REMATCH[1]}"
          dir="${BASH_REMATCH[3]}"
          key="${ver}:${dir}"
          if [ -n "${dir_seen[$key]:-}" ]; then dup_count=$((dup_count + 1)); fi
          dir_seen[$key]=1
          ver_files[$ver]=$((${ver_files[$ver]:-0} + 1))
        fi
      done
      for ver in "${!ver_files[@]}"; do
        if [ "${ver_files[$ver]}" -gt 2 ]; then dup_count=$((dup_count + 1)); fi
      done

      emit R1_UP_DOWN_PAIR_EXIT "$pair_exit"
      emit R1_UP_HAS_TABLE "$up_table"
      emit R1_UP_HAS_COLUMNS "$up_cols"
      emit R1_DOWN_DROPS "$down_drops"
      emit R1_OLD_FILES_ABSENT "$old_files_absent"
      emit R1_DB_ARTIFACTS_NEW "$db_artifacts_new"
      emit R1_DB_ARTIFACTS_OLD_ABSENT "$db_artifacts_old_absent"
      emit R1_VERIFY_3817_UPDATED "$verify3817"
      emit R1_3827_INTACT "$intact3827"
      emit R1_DUPLICATE_VERSION_COUNT "$dup_count"
      expect R1_UP_DOWN_PAIR_EXIT "$pair_exit" 0 || failed=1
      expect R1_UP_HAS_TABLE "$up_table" 1 || failed=1
      expect R1_UP_HAS_COLUMNS "$up_cols" 1 || failed=1
      expect R1_DOWN_DROPS "$down_drops" 1 || failed=1
      expect R1_OLD_FILES_ABSENT "$old_files_absent" 1 || failed=1
      expect R1_DB_ARTIFACTS_NEW "$db_artifacts_new" 1 || failed=1
      expect R1_DB_ARTIFACTS_OLD_ABSENT "$db_artifacts_old_absent" 1 || failed=1
      expect R1_VERIFY_3817_UPDATED "$verify3817" 1 || failed=1
      expect R1_3827_INTACT "$intact3827" 1 || failed=1
      expect R1_DUPLICATE_VERSION_COUNT "$dup_count" 0 || failed=1
      return "$failed"
      ;;
    r2)
      go_env
      local log="$WORK/r2.log"
      local cmd="cd '$REPO/backend' || exit 2; go test ./database -run '^TestMigrationVersionsUnique3299\$' -count=1 -v"
      local rc
      run_go_locked "$log" "$cmd"
      rc=$?
      local test_exit=0 ran=1 versions_unique=1 dup_absent=1
      if [ "$rc" -ne 0 ]; then test_exit=1; fi
      if ! grep -q '^--- PASS: TestMigrationVersionsUnique3299' "$log" 2>/dev/null; then ran=0; fi
      if ! grep -q 'R3_VERSIONS_UNIQUE=1' "$log" 2>/dev/null; then versions_unique=0; fi
      if grep -q 'duplicate migration file' "$log" 2>/dev/null || grep -q 'ErrDuplicateMigration' "$log" 2>/dev/null; then dup_absent=0; fi
      info "r2 go_test_rc=$rc"
      sed 's/^/# log: /' "$log" 2>/dev/null | tail -n 40 || true
      emit R2_DATABASE_TEST_EXIT "$test_exit"
      emit R2_DATABASE_TEST_RAN "$ran"
      emit R2_VERSIONS_UNIQUE "$versions_unique"
      emit R2_DUPLICATE_ERROR_ABSENT "$dup_absent"
      expect R2_DATABASE_TEST_EXIT "$test_exit" 0 || failed=1
      expect R2_DATABASE_TEST_RAN "$ran" 1 || failed=1
      expect R2_VERSIONS_UNIQUE "$versions_unique" 1 || failed=1
      expect R2_DUPLICATE_ERROR_ABSENT "$dup_absent" 1 || failed=1
      return "$failed"
      ;;
    r3)
      go_env
      export TUNELOOP_TEST_DB="tuneloop_test_$ISSUE"
      local log="$WORK/r3.log"
      local cmd="cd '$REPO/backend' || exit 2; go test ./handlers -run '^TestDatabaseIsolation\$' -count=1 -v"
      local rc
      run_go_locked "$log" "$cmd"
      rc=$?
      local test_exit=0 ran=1 prepare_ok=1 dup_absent=1
      if [ "$rc" -ne 0 ]; then test_exit=1; fi
      if ! grep -q '^--- PASS: TestDatabaseIsolation' "$log" 2>/dev/null; then ran=0; fi
      if grep -q 'FATAL: prepare run database' "$log" 2>/dev/null || [ "$ran" -ne 1 ]; then prepare_ok=0; fi
      if grep -q 'duplicate migration file' "$log" 2>/dev/null || grep -q 'ErrDuplicateMigration' "$log" 2>/dev/null; then dup_absent=0; fi
      info "r3 go_test_rc=$rc"
      sed 's/^/# log: /' "$log" 2>/dev/null | tail -n 40 || true
      emit R3_HANDLERS_TEST_EXIT "$test_exit"
      emit R3_HANDLERS_TEST_RAN "$ran"
      emit R3_HANDLERS_PREPARE_OK "$prepare_ok"
      emit R3_DUPLICATE_ERROR_ABSENT "$dup_absent"
      expect R3_HANDLERS_TEST_EXIT "$test_exit" 0 || failed=1
      expect R3_HANDLERS_TEST_RAN "$ran" 1 || failed=1
      expect R3_HANDLERS_PREPARE_OK "$prepare_ok" 1 || failed=1
      expect R3_DUPLICATE_ERROR_ABSENT "$dup_absent" 1 || failed=1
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
    if out="$(verify_lib_finish "$ISSUE" --dir "$OUT_DIR" 2>&1)"; then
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
