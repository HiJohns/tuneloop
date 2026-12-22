#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3685.sh — evidence runner for #3685
#   staff/members 用 IAM sub 直查本地 site_members.user_id 导致网点管理员 403
#
# 用法：bash scripts/verify-3685.sh <r1|r2|all> [row ...]
#   r1  docs/evidence/3685/R1-staff-members-iam-sub-fix.txt
#       go build ./... + handlers 定向测试 TestStaffMembersIamSub3685（IAM sub →
#       本地 id 解析、网点管理员/员工 200、本地 id 回退、无网点/未知 sub 403 负例）
#   r2  docs/evidence/3685/R2-staff-members-regression.txt
#       既有 8 个 TestStaffMembers* 回归用例全部通过（本地 users.id 调用兼容）
#   all 顺序生成 r1、r2 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3685/plan.md）。
#   * 重命令（go）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3685.sh <r1|r2|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3685.sh <r1|r2|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3685
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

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

# Test DB defaults (same convention as other repo verify runners).
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"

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

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() { # tok <tokens-file> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-staff-members-iam-sub-fix.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-staff-members-regression.txt" ;;
  esac
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      local failed=0
      local build_log="$WORK/r1-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r1 go_build_exit=$build_rc"
      emit BACKEND_BUILD_EXIT "$build_exit"
      expect BACKEND_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 40 "$build_log" >&2 || true
      fi

      local log="$WORK/r1-go.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestStaffMembersIamSub3685$' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      info "r1 go_test_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '[A-Z][A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true

      local tests_exit=0
      [ "$rc" -eq 0 ] || tests_exit=1
      emit BACKEND_TESTS_EXIT "$tests_exit"
      expect BACKEND_TESTS_EXIT "$tests_exit" 0 || failed=1

      local tokens=(
        IAM_SUB_DIFFERS_LOCAL_ID
        NEGATIVE_RAW_SUB_LOOKUP_EMPTY
        RESOLVED_LOCAL_ID_MATCH
        SITE_ADMIN_IAMSUB_200
        SITE_ADMIN_TOTAL
        SITE_ADMIN_SELF_VISIBLE
        SITE_MEMBER_VISIBLE
        CROSS_SITE_HIDDEN
        SITE_MEMBER_IAMSUB_200
        LOCAL_ID_FALLBACK_200
        NO_SITE_403
        UNKNOWN_SUB_403
      )
      for token in "${tokens[@]}"; do
        local want=1
        [ "$token" = "SITE_ADMIN_TOTAL" ] && want=2
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "$want" || failed=1
      done
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        strip_ansi "$log" | tail -n 80 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      local failed=0
      local log="$WORK/r2-go.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestStaffMembers(Aggregate_2386|Scope_2386|Platform_2386|DefaultScope_2386|IdentityRoles_2386|MerchantRole_2386|DirectIsolation_2386|Shadow2391)$' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      info "r2 go_test_exit=$rc"
      strip_ansi "$log" > "$WORK/r2-go-clean.log" || true

      local case_count
      case_count="$(grep -cE '^--- PASS: TestStaffMembers' "$WORK/r2-go-clean.log" 2>/dev/null || true)"
      case "$case_count" in ''|*[!0-9]*) case_count=0 ;; esac
      local tests_exit=0
      [ "$rc" -eq 0 ] || tests_exit=1
      local staff_pass=0
      if [ "$rc" -eq 0 ] && [ "$case_count" -eq 8 ]; then
        staff_pass=1
      fi
      info "r2 regression_cases=$case_count"
      emit REGRESSION_TESTS_EXIT "$tests_exit"
      emit REGRESSION_CASE_COUNT "$case_count"
      emit REGRESSION_STAFF_MEMBERS_PASS "$staff_pass"
      expect REGRESSION_TESTS_EXIT "$tests_exit" 0 || failed=1
      expect REGRESSION_CASE_COUNT "$case_count" 8 || failed=1
      expect REGRESSION_STAFF_MEMBERS_PASS "$staff_pass" 1 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# go regression failure tail:" >&2
        tail -n 80 "$WORK/r2-go-clean.log" >&2 || true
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
