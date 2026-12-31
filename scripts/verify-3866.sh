#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3866.sh — evidence runner for #3866
#   gate-wave tuneloop-backend/database duplicate migration version (20261230002)
#
# 用法：bash scripts/verify-3866.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3866/R1-migration-gate-tests.txt
#       database 定向测试：整目录 (version,direction) 唯一 + P4 批 1 演练库回放
#   r2  docs/evidence/3866/R2-migration-version-unique-static.txt
#       迁移改名/工件版本/verify-3817 脚本/目录唯一性与 max 版本静态断言
#   r3  docs/evidence/3866/R3-go-build.txt
#       go build ./... 全模块编译冒烟
#
# 约定（#3046）：首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#   （verify_lib_finish 对账；token 唯一源 = docs/evidence/3866/plan.md）。
#   重命令（go test / go build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3866.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3866.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3866
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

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

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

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
    r1) printf '%s\n' "$OUT_DIR/R1-migration-gate-tests.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-migration-version-unique-static.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-go-build.txt" ;;
  esac
}

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  unset TUNELOOP_TEST_ALLOW_SKIP
  export TENANT_ID_DRILL_STRICT=1
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

rc_of() {
  local f="$1"
  if [ -f "$f" ]; then cat "$f"; else printf '1\n'; fi
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      go_env
      local unique_log="$WORK/r1-unique.log" drill_log="$WORK/r1-drill.log"

      ( cd "$REPO/backend" && heavy go test ./database \
          -run 'TestMigrationVersionsUnique3299' -count=1 -v ) > "$unique_log" 2>&1
      printf '%s\n' "$?" > "$WORK/r1-unique.rc"

      ( cd "$REPO/backend" && heavy go test ./database \
          -run 'TestTenantIDP4Batch1' -count=1 -v ) > "$drill_log" 2>&1
      printf '%s\n' "$?" > "$WORK/r1-drill.rc"

      local unique_rc drill_rc unique_exit=1 drill_exit=1
      unique_rc="$(rc_of "$WORK/r1-unique.rc")"
      drill_rc="$(rc_of "$WORK/r1-drill.rc")"
      [ "$unique_rc" -eq 0 ] && unique_exit=0
      [ "$drill_rc" -eq 0 ] && drill_exit=0
      local go_exit=1
      if [ "$unique_exit" -eq 0 ] && [ "$drill_exit" -eq 0 ]; then go_exit=0; fi
      emit R1_GO_TEST_EXIT "$go_exit"
      expect R1_GO_TEST_EXIT "$go_exit" 0 || failed=1

      local versions_unique=0
      if grep -q 'R3_VERSIONS_UNIQUE=1' "$unique_log" 2>/dev/null \
         && ! grep -q 'duplicate migration file' "$unique_log" 2>/dev/null; then
        versions_unique=1
      fi
      emit R1_VERSIONS_UNIQUE "$versions_unique"
      expect R1_VERSIONS_UNIQUE "$versions_unique" 1 || failed=1

      local replay_ok=0
      if grep -q 'DRILL_MIGRATIONS_APPLIED=1' "$drill_log" 2>/dev/null \
         && ! grep -q 'DRILL_DB_BUILD=FAIL' "$drill_log" 2>/dev/null; then
        replay_ok=1
      fi
      emit R1_P4_DRILL_REPLAY_OK "$replay_ok"
      expect R1_P4_DRILL_REPLAY_OK "$replay_ok" 1 || failed=1

      local p4_passed=0 p4_skipped=0
      p4_passed="$(grep -cE '^--- PASS: TestTenantIDP4Batch1' "$drill_log" 2>/dev/null || true)"
      p4_skipped="$(grep -cE '^--- SKIP: TestTenantIDP4Batch1' "$drill_log" 2>/dev/null || true)"
      case "${p4_passed:-}" in ''|*[!0-9]*) p4_passed=0 ;; esac
      case "${p4_skipped:-}" in ''|*[!0-9]*) p4_skipped=0 ;; esac
      if [ "$p4_skipped" -gt 0 ]; then
        p4_passed=0
      fi
      emit R1_P4_TESTS_PASSED "$p4_passed"
      expect R1_P4_TESTS_PASSED "$p4_passed" 5 || failed=1

      echo "# --- TestMigrationVersionsUnique3299 (exit=$unique_rc) ---"
      cat "$unique_log"
      echo "# --- TestTenantIDP4Batch1 (exit=$drill_rc) ---"
      cat "$drill_log"
      return "$failed"
      ;;
    r2)
      local new_up="backend/database/migrations/20261230003_settlement_receiver_auth.up.sql"
      local new_down="backend/database/migrations/20261230003_settlement_receiver_auth.down.sql"
      local old_up="backend/database/migrations/20261230002_settlement_receiver_auth.up.sql"
      local old_down="backend/database/migrations/20261230002_settlement_receiver_auth.down.sql"
      local db_go="backend/database/db.go"
      local verify_3817="scripts/verify-3817.sh"

      local new_pair_exit=1
      if [ -s "$new_up" ] && [ -s "$new_down" ]; then new_pair_exit=0; fi
      emit R2_NEW_PAIR_EXIT "$new_pair_exit"
      expect R2_NEW_PAIR_EXIT "$new_pair_exit" 0 || failed=1

      local content=0
      if grep -q 'CREATE TABLE IF NOT EXISTS settlement_receiver_auths' "$new_up" 2>/dev/null \
         && grep -q 'receiver_name' "$new_up" 2>/dev/null \
         && grep -q 'receiver_account_masked' "$new_up" 2>/dev/null \
         && grep -q 'DROP TABLE IF EXISTS settlement_receiver_auths' "$new_down" 2>/dev/null \
         && grep -q 'DROP COLUMN IF EXISTS receiver_name' "$new_down" 2>/dev/null \
         && grep -q 'DROP COLUMN IF EXISTS receiver_account_masked' "$new_down" 2>/dev/null; then
        content=1
      fi
      emit R2_UP_DOWN_CONTENT "$content"
      expect R2_UP_DOWN_CONTENT "$content" 1 || failed=1

      local old_absent=0
      if [ ! -e "$old_up" ] && [ ! -e "$old_down" ]; then old_absent=1; fi
      emit R2_OLD_FILES_ABSENT "$old_absent"
      expect R2_OLD_FILES_ABSENT "$old_absent" 1 || failed=1

      local db_new=0
      if grep -q '{20261230003, "settlement_receiver_auths"' "$db_go" 2>/dev/null \
         && grep -q '{20261230003, "merchant_settlement_configs", "receiver_name"' "$db_go" 2>/dev/null \
         && grep -q '{20261230003, "merchant_settlement_configs", "receiver_account_masked"' "$db_go" 2>/dev/null; then
        db_new=1
      fi
      emit R2_DB_ARTIFACTS_NEW "$db_new"
      expect R2_DB_ARTIFACTS_NEW "$db_new" 1 || failed=1

      local db_old
      db_old="$(grep -cE '\{20261230002, "(settlement_receiver_auths|merchant_settlement_configs)", "(receiver_name|receiver_account_masked)?"' "$db_go" 2>/dev/null || true)"
      case "${db_old:-}" in ''|*[!0-9]*) db_old=999 ;; esac
      emit R2_DB_ARTIFACTS_OLD "$db_old"
      expect R2_DB_ARTIFACTS_OLD "$db_old" 0 || failed=1

      local identity_intact=0
      if grep -q '{20261230002, "identity_media_purge_tasks"' "$db_go" 2>/dev/null \
         && grep -q '{20261230002, "media_assets", "content_sha256"' "$db_go" 2>/dev/null; then
        identity_intact=1
      fi
      emit R2_IDENTITY_ARTIFACTS_INTACT "$identity_intact"
      expect R2_IDENTITY_ARTIFACTS_INTACT "$identity_intact" 1 || failed=1

      local verify_updated=0
      if ! grep -q '20261230002_settlement' "$verify_3817" 2>/dev/null \
         && ! grep -q '{20261230002, "settlement_receiver_auths"' "$verify_3817" 2>/dev/null \
         && ! grep -q '{20261230002, "merchant_settlement_configs", "receiver_' "$verify_3817" 2>/dev/null \
         && grep -q '20261230003_settlement_receiver_auth.up.sql' "$verify_3817" 2>/dev/null \
         && grep -q '20261230003_settlement_receiver_auth.down.sql' "$verify_3817" 2>/dev/null \
         && grep -q '{20261230003, "settlement_receiver_auths"' "$verify_3817" 2>/dev/null \
         && grep -q '{20261230003, "merchant_settlement_configs", "receiver_name"' "$verify_3817" 2>/dev/null \
         && grep -q '{20261230003, "merchant_settlement_configs", "receiver_account_masked"' "$verify_3817" 2>/dev/null; then
        verify_updated=1
      fi
      emit R2_VERIFY_SCRIPT_UPDATED "$verify_updated"
      expect R2_VERIFY_SCRIPT_UPDATED "$verify_updated" 1 || failed=1

      local dir_dupes=""
      dir_dupes="$(find backend/database/migrations -maxdepth 1 -type f -name '*.sql' -printf '%f\n' 2>/dev/null \
        | sed -nE 's/^([0-9]+)_.*\.(up|down)\.sql$/\1.\2/p' | sort | uniq -d)"
      local dir_unique=0
      [ -z "$dir_dupes" ] && dir_unique=1
      emit R2_DIR_VERSIONS_UNIQUE "$dir_unique"
      expect R2_DIR_VERSIONS_UNIQUE "$dir_unique" 1 || failed=1

      local max_version
      max_version="$(find backend/database/migrations -maxdepth 1 -type f -name '*.sql' -printf '%f\n' 2>/dev/null \
        | sed -nE 's/^([0-9]+)_.*\.(up|down)\.sql$/\1/p' | sort -n | tail -n 1)"
      local max_ok=0
      [ "$max_version" = "20261230003" ] && max_ok=1
      emit R2_MAX_VERSION_OK "$max_ok"
      expect R2_MAX_VERSION_OK "$max_ok" 1 || failed=1

      info "r2 new_pair_exit=$new_pair_exit content=$content old_absent=$old_absent db_new=$db_new db_old=$db_old identity_intact=$identity_intact verify_updated=$verify_updated dir_unique=$dir_unique max_version=$max_version dupes=${dir_dupes:-none}"
      return "$failed"
      ;;
    r3)
      go_env
      local build_log="$WORK/r3-build.log"
      ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1
      local build_rc="$?"
      local build_exit=1
      [ "$build_rc" -eq 0 ] && build_exit=0
      emit R3_GO_BUILD_EXIT "$build_exit"
      expect R3_GO_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:"
        tail -n 80 "$build_log" || true
      fi
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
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
    grep -E '^# CHECK:.*MISMATCH' "$body" >&2 || true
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
