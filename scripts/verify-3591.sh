#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3591.sh — evidence runner for #3591
#   邀请/查找用户按手机号/邮箱查询未过滤 deleted_at/status
#
# 用法：bash scripts/verify-3591.sh <r1|r2|r3|all>
#   r1  docs/evidence/3591/R1-invite-deleted-filter.txt
#       cd backend && go test ./handlers -run '^TestInviteDeletedFilter3591$' -count=1 -v
#   r2  docs/evidence/3591/R2-staff-invite-deleted-filter.txt
#       cd backend && go test ./handlers -run '^TestSendStaffInviteDeletedFilter3591$' -count=1 -v
#   r3  docs/evidence/3591/R3-build-regression.txt
#       cd backend && go build ./... + 既有邀请定向回归 + 查询静态守护
#   all 顺序生成 r1/r2/r3 并对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 的唯一源是 docs/evidence/3591/plan.md 合同）。
#   * 重命令经 heavy-run.sh --scope host 单条持锁；不跑全量 go test ./...。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3591
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"
# shellcheck source=scripts/go-test-guard.sh
. "$REPO/scripts/go-test-guard.sh"
GTG_DISABLE=1

# Regenerating tracked artifacts under docs/evidence/<N>/ must not flip dirty.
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

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3591}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3591}"
MAIN_ROOT="$(dirname "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || git -C "$REPO" rev-parse --git-common-dir)")"
export TMPDIR="${TMPDIR:-$MAIN_ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
unset TUNELOOP_TEST_ALLOW_SKIP
mkdir -p "$TMPDIR" "$GOCACHE"

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-HEAD}"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }

tok() { # tok <log> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-invite-deleted-filter.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-staff-invite-deleted-filter.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-build-regression.txt" ;;
  esac
}

run_row() { # run_row <mode> <out-file>
  local row="$1" out="$2"
  case "$row" in
    r1)
      local log="$WORK/r1.log" rc=0 guard_rc=0 ok=0
      ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestInviteDeletedFilter3591$' -count=1 -v ) > "$log" 2>&1 || rc=$?
      gtg_verify_log "$log" "issue-$ISSUE-r1" > "$WORK/r1-guard.txt" 2>&1 || guard_rc=$?
      local go_exit=0
      [ "$rc" -eq 0 ] && [ "$guard_rc" -eq 0 ] || go_exit=1
      {
        printf '%s\n' "$PROV"
        echo "# R1 findUserByIdentifier live predicate + member invite entry points (go_test_rc=$rc guard_rc=$guard_rc)"
        emit R1_DELETED_PHONE_MISS "$(tok "$log" R1_DELETED_PHONE_MISS)"
        emit R1_DELETED_EMAIL_MISS "$(tok "$log" R1_DELETED_EMAIL_MISS)"
        emit R1_ACTIVE_WINS_PHONE "$(tok "$log" R1_ACTIVE_WINS_PHONE)"
        emit R1_ACTIVE_WINS_EMAIL "$(tok "$log" R1_ACTIVE_WINS_EMAIL)"
        emit R1_NEWEST_ACTIVE_WINS "$(tok "$log" R1_NEWEST_ACTIVE_WINS)"
        emit R1_APPLY_LINK_ACTIVE "$(tok "$log" R1_APPLY_LINK_ACTIVE)"
        emit R1_MERCHANT_INVITE_LINK_ACTIVE "$(tok "$log" R1_MERCHANT_INVITE_LINK_ACTIVE)"
        emit R1_GO_TEST_EXIT "$go_exit"
        if [ "$go_exit" -eq 0 ] \
          && [ "$(tok "$log" R1_DELETED_PHONE_MISS)" = "1" ] \
          && [ "$(tok "$log" R1_DELETED_EMAIL_MISS)" = "1" ] \
          && [ "$(tok "$log" R1_ACTIVE_WINS_PHONE)" = "1" ] \
          && [ "$(tok "$log" R1_ACTIVE_WINS_EMAIL)" = "1" ] \
          && [ "$(tok "$log" R1_NEWEST_ACTIVE_WINS)" = "1" ] \
          && [ "$(tok "$log" R1_APPLY_LINK_ACTIVE)" = "1" ] \
          && [ "$(tok "$log" R1_MERCHANT_INVITE_LINK_ACTIVE)" = "1" ]; then
          ok=1
        fi
        emit R1_OK "$ok"
      } > "$out"
      if [ "$rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        tail -n 40 "$log" >&2 || true
      fi
      [ "$ok" -eq 1 ]
      ;;
    r2)
      local log="$WORK/r2.log" rc=0 guard_rc=0 ok=0
      ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestSendStaffInviteDeletedFilter3591$' -count=1 -v ) > "$log" 2>&1 || rc=$?
      gtg_verify_log "$log" "issue-$ISSUE-r2" > "$WORK/r2-guard.txt" 2>&1 || guard_rc=$?
      local go_exit=0
      [ "$rc" -eq 0 ] && [ "$guard_rc" -eq 0 ] || go_exit=1
      {
        printf '%s\n' "$PROV"
        echo "# R2 SendStaffInvite live predicate reuse + production entry POST /api/sites/:id/invites/send (go_test_rc=$rc guard_rc=$guard_rc)"
        emit R2_ACTIVE_INVITE_LINKED "$(tok "$log" R2_ACTIVE_INVITE_LINKED)"
        emit R2_EMAIL_ACTIVE_LINKED "$(tok "$log" R2_EMAIL_ACTIVE_LINKED)"
        emit R2_DELETED_ONLY_404 "$(tok "$log" R2_DELETED_ONLY_404)"
        emit R2_DELETED_ONLY_NO_INVITE "$(tok "$log" R2_DELETED_ONLY_NO_INVITE)"
        emit R2_NOTIFY_ACTIVE "$(tok "$log" R2_NOTIFY_ACTIVE)"
        emit R2_GO_TEST_EXIT "$go_exit"
        if [ "$go_exit" -eq 0 ] \
          && [ "$(tok "$log" R2_ACTIVE_INVITE_LINKED)" = "1" ] \
          && [ "$(tok "$log" R2_EMAIL_ACTIVE_LINKED)" = "1" ] \
          && [ "$(tok "$log" R2_DELETED_ONLY_404)" = "1" ] \
          && [ "$(tok "$log" R2_DELETED_ONLY_NO_INVITE)" = "1" ] \
          && [ "$(tok "$log" R2_NOTIFY_ACTIVE)" = "1" ]; then
          ok=1
        fi
        emit R2_OK "$ok"
      } > "$out"
      if [ "$rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        tail -n 40 "$log" >&2 || true
      fi
      [ "$ok" -eq 1 ]
      ;;
    r3)
      local build_log="$WORK/r3-build.log" reg_log="$WORK/r3-reg.log"
      local build_rc=0 reg_rc=0 reg_guard_rc=0
      ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1 || build_rc=$?
      ( cd "$REPO/backend" && heavy go test ./handlers -count=1 \
        -run '^(TestInviteRoleLabel3061|TestInviteToMerchantMerchantScopeFixed_2403|TestMemberInvite2114_ApplyCreatesPendingApprovalAndNotifies|TestMemberInvite2114_DirectMerchantInvite|TestAcceptInvite_Guards)$' \
        ) > "$reg_log" 2>&1 || reg_rc=$?
      gtg_verify_log "$reg_log" "issue-$ISSUE-r3-regression" > "$WORK/r3-guard.txt" 2>&1 || reg_guard_rc=$?

      local member_src="backend/handlers/member_invite_2114.go"
      local staff_src="backend/handlers/staff_invite.go"

      shared_filter_present() { # <file>
        grep -Fq 'deleted_at IS NULL' "$1" \
          && grep -Fq 'status <>' "$1" \
          && grep -Fq 'created_at DESC' "$1"
      }
      unfiltered_inline_query() { # <file> -> 1 when the old inline query is present
        if grep -Fq 'phone = ? OR email = ?' "$1" \
          && ! grep -Fq 'findUserByIdentifier(db' "$1"; then
          printf '1\n'
        elif grep -Fq 'db.Where("phone = ? OR email = ?"' "$1"; then
          printf '1\n'
        else
          printf '0\n'
        fi
      }

      local filter_ok=0 inline_ok=0 neg_ok=0
      if shared_filter_present "$member_src" && grep -Fq 'findUserByIdentifier(db, identifier)' "$staff_src"; then
        filter_ok=1
      fi
      local inline_query
      inline_query="$(unfiltered_inline_query "$staff_src")"
      if [ "$inline_query" = "0" ]; then inline_ok=1; fi

      # Negative detectors: mutated copies must be rejected.
      grep -v 'deleted_at IS NULL' "$member_src" > "$WORK/neg-member.go" 2>/dev/null || true
      local neg_filter_red=0
      if ! shared_filter_present "$WORK/neg-member.go"; then neg_filter_red=1; fi
      cp "$staff_src" "$WORK/neg-staff.go"
      printf '\n// negative injection\ndb.Where("phone = ? OR email = ?", identifier, identifier)\n' >> "$WORK/neg-staff.go"
      local neg_inline_red=0
      if [ "$(unfiltered_inline_query "$WORK/neg-staff.go")" = "1" ]; then neg_inline_red=1; fi
      if [ "$neg_filter_red" = "1" ] && [ "$neg_inline_red" = "1" ]; then neg_ok=1; fi

      local reg_exit=0
      [ "$reg_rc" -eq 0 ] && [ "$reg_guard_rc" -eq 0 ] || reg_exit=1
      local ok=0
      if [ "$build_rc" -eq 0 ] && [ "$reg_exit" -eq 0 ] && [ "$filter_ok" -eq 1 ] \
        && [ "$inline_ok" -eq 1 ] && [ "$neg_ok" -eq 1 ]; then
        ok=1
      fi
      {
        printf '%s\n' "$PROV"
        echo "# R3 go build ./... + existing invite regressions + query static guards (build_rc=$build_rc regression_rc=$reg_rc guard_rc=$reg_guard_rc)"
        emit R3_BUILD_EXIT "$build_rc"
        emit R3_REGRESSION_EXIT "$reg_exit"
        emit R3_SHARED_FILTER_PRESENT "$filter_ok"
        emit R3_UNFILTERED_INLINE_QUERY "$inline_query"
        emit R3_OK "$ok"
        echo "# NEG_DETECTOR_FILTER_REJECTED=$neg_filter_red NEG_DETECTOR_INLINE_REJECTED=$neg_inline_red"
      } > "$out"
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 30 "$build_log" >&2 || true
      fi
      if [ "$reg_exit" -ne 0 ]; then
        echo "# regression failure tail:" >&2
        tail -n 40 "$reg_log" >&2 || true
      fi
      [ "$ok" -eq 1 ]
      ;;
  esac
}

strip_finish_lines() { # <file>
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

case "$MODE" in
  all)
    rc=0
    for m in r1 r2 r3; do
      tmp="$WORK/out-$m.txt"
      run_row "$m" "$tmp" || rc=1
      strip_finish_lines "$tmp" > "$(artifact_for "$m")"
    done
    finalize || rc=1
    exit "$rc"
    ;;
  r1|r2|r3)
    tmp="$WORK/out-$MODE.txt"
    rc=0
    run_row "$MODE" "$tmp" || rc=1
    strip_finish_lines "$tmp" > "$(artifact_for "$MODE")"
    if all_artifacts_exist; then
      if ! finalize; then rc=1; fi
    else
      echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
    fi
    exit "$rc"
    ;;
esac
