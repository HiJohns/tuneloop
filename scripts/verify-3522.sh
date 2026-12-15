#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3522.sh — Evidence Contract executor for issue #3522
#
# Usage:
#   bash scripts/verify-3522.sh <r1|r2|r3>
#
#   r1 → docs/evidence/3522/R1-scheduler-redgreen.txt
#   r2 → docs/evidence/3522/R2-expired-return.txt
#   r3 → docs/evidence/3522/R3-build-neighbor.txt
#
# Contract tokens live only in docs/evidence/3522/plan.md (Evidence Contract).
# This runner sources scripts/verify-lib.sh, writes provenance first and
# reconciles via verify_lib_finish. Artifacts are built in tmp first and copied
# to docs/evidence after reconciliation so tracked changes do not flip dirty.
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"
# shellcheck source=scripts/go-test-guard.sh
. "$ROOT/scripts/go-test-guard.sh"

ISSUE=3522
MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *)
    echo "usage: bash scripts/verify-3522.sh r1|r2|r3" >&2
    exit 2
    ;;
esac

export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3522}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
unset TUNELOOP_TEST_ALLOW_SKIP

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
BACKEND="$ROOT/backend"
STAGE="$ROOT/tmp/verify-3522-stage"
mkdir -p "$ROOT/tmp" "$STAGE/docs/evidence/$ISSUE"

# run_heavy <dir> <cmd...> — single heavy command under the host lock.
run_heavy() {
  local dir="$1"
  shift
  if [ -x "$HEAVY_RUN" ]; then
    ( cd "$dir" && "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@" )
  else
    ( cd "$dir" && "$@" )
  fi
}

emit() { verify_lib_emit "$1"; }

val() {
  local v
  v="$(grep -oE "$2" "$1" 2>/dev/null | tail -1 | sed -E "s/^$2\$/\1/")"
  printf '%s\n' "${v:--}"
}

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

publish() { # <artifact-name> <tmp-artifact>
  local name="$1" tmp="$2"
  cp "$tmp" "$STAGE/docs/evidence/$ISSUE/$name"
  local out rc
  out="$(verify_lib_finish "$ISSUE" --dir "$STAGE" 2>&1)"
  rc=$?
  {
    printf '%s\n' "$out"
  } >> "$tmp"
  mkdir -p "$ROOT/docs/evidence/$ISSUE"
  cp "$tmp" "$ROOT/docs/evidence/$ISSUE/$name"
  printf '%s\n' "$out"
  return "$rc"
}

# ---------------------------------------------------------------------------
# R1 — overdue scheduler boundary + timezone helper + old/new red-green
# ---------------------------------------------------------------------------
row_r1() {
  local art_name="R1-scheduler-redgreen.txt"
  local svc_log="$ROOT/tmp/verify-$ISSUE-r1-services.log"
  local h_log="$ROOT/tmp/verify-$ISSUE-r1-handlers.log"
  local logic_log="$ROOT/tmp/verify-$ISSUE-r1-logic.log"
  local tmp_art="$ROOT/tmp/verify-$ISSUE-r1.txt"
  local logic_dir="$BACKEND/tmp_verify3522_logic"
  local logic_rc=0

  run_heavy "$BACKEND" go test ./services -run '^TestBusinessDate(Start)?In_' -count=1 -v > "$svc_log" 2>&1
  local svc_rc=$?
  run_heavy "$BACKEND" go test ./handlers -run '^TestOverdueScheduler_(EndDateTodayStaysInLease|EndDateYesterdayExpires|TransitionToExpiredOnly|NoTransitionWhenNotDue)$' -count=1 -v > "$h_log" 2>&1
  local h_rc=$?

  mkdir -p "$logic_dir"
  cat > "$logic_dir/main.go" <<'EOF'
package main

import (
	"fmt"
	"time"

	"tuneloop-backend/services"
)

func main() {
	loc := time.FixedZone("Asia/Shanghai", 8*3600)
	now := time.Date(2026, 12, 15, 16, 50, 44, 0, loc)
	endDate := "2026-12-15"

	oldToday := now.Truncate(24 * time.Hour).Format("2006-01-02")
	oldExpire := 0
	if endDate <= oldToday {
		oldExpire = 1
	}
	newToday := services.BusinessDateIn(now, loc)
	newExpire := 0
	if endDate < newToday {
		newExpire = 1
	}
	fmt.Printf("OLD_LOGIC_PREMATURE_EXPIRE=%d\n", oldExpire)
	fmt.Printf("NEW_LOGIC_PREMATURE_EXPIRE=%d\n", newExpire)
}
EOF
  run_heavy "$BACKEND" go run ./tmp_verify3522_logic > "$logic_log" 2>&1 || logic_rc=$?
  rm -rf "$logic_dir"

  local svc_guard h_guard svc_guard_rc h_guard_rc
  svc_guard="$(gtg_verify_log "$svc_log" "r1-services" 2>&1)"; svc_guard_rc=$?
  h_guard="$(gtg_verify_log "$h_log" "r1-handlers" 2>&1)"; h_guard_rc=$?

  local tests_exit=0
  [ "$svc_rc" -eq 0 ] || tests_exit=1
  [ "$h_rc" -eq 0 ] || tests_exit=1
  [ "$svc_guard_rc" -eq 0 ] || tests_exit=1
  [ "$h_guard_rc" -eq 0 ] || tests_exit=1
  [ "$logic_rc" -eq 0 ] || tests_exit=1

  {
    printf '%s\n' "$PROV"
    echo "# R1 overdue scheduler boundary + Asia/Shanghai calendar date (old Truncate(24h) vs BusinessDateIn)"
    echo "# go test ./services -run '^TestBusinessDate(Start)?In_' -count=1 (rc=$svc_rc)"
    echo "# go test ./handlers -run '^TestOverdueScheduler_(EndDateTodayStaysInLease|EndDateYesterdayExpires|TransitionToExpiredOnly|NoTransitionWhenNotDue)\$' -count=1 (rc=$h_rc)"
    echo "# old/new logic comparison: 2026-12-15 16:50 Asia/Shanghai, end_date=2026-12-15 (rc=$logic_rc)"
    emit "SCHED_END_TODAY_IN_LEASE=$(val "$h_log" 'SCHED_END_TODAY_IN_LEASE=([0-9]+)')"
    emit "SCHED_END_YESTERDAY_EXPIRED=$(val "$h_log" 'SCHED_END_YESTERDAY_EXPIRED=([0-9]+)')"
    emit "SCHED_TZ_EARLY_MORNING_DATE_OK=$(val "$svc_log" 'SCHED_TZ_EARLY_MORNING_DATE_OK=([0-9]+)')"
    emit "OLD_LOGIC_PREMATURE_EXPIRE=$(val "$logic_log" 'OLD_LOGIC_PREMATURE_EXPIRE=([0-9]+)')"
    emit "NEW_LOGIC_PREMATURE_EXPIRE=$(val "$logic_log" 'NEW_LOGIC_PREMATURE_EXPIRE=([0-9]+)')"
    emit "R1_TESTS_EXIT=$tests_exit"
    printf '%s\n' "$svc_guard"
    printf '%s\n' "$h_guard"
  } > "$tmp_art"

  publish "$art_name" "$tmp_art"
}

# ---------------------------------------------------------------------------
# R2 — expired → returning allowed; history from=expired; completed rejected
# ---------------------------------------------------------------------------
row_r2() {
  local art_name="R2-expired-return.txt"
  local log="$ROOT/tmp/verify-$ISSUE-r2.log"
  local tmp_art="$ROOT/tmp/verify-$ISSUE-r2.txt"

  run_heavy "$BACKEND" go test ./handlers -run '^TestReturnOrder_(ExpiredToReturning|CompletedRejected)$' -count=1 -v > "$log" 2>&1
  local test_rc=$?

  local guard guard_rc
  guard="$(gtg_verify_log "$log" "r2-return" 2>&1)"; guard_rc=$?

  local tests_exit=0
  [ "$test_rc" -eq 0 ] || tests_exit=1
  [ "$guard_rc" -eq 0 ] || tests_exit=1

  {
    printf '%s\n' "$PROV"
    echo "# R2 ReturnOrder expired→returning + history StatusFrom + completed negative (rc=$test_rc)"
    echo "# ./handlers -run '^TestReturnOrder_(ExpiredToReturning|CompletedRejected)\$' -count=1"
    emit "RETURN_EXPIRED_HTTP=$(val "$log" 'RETURN_EXPIRED_HTTP=([0-9]+)')"
    emit "RETURN_EXPIRED_STATUS_RETURNING=$(val "$log" 'RETURN_EXPIRED_STATUS_RETURNING=([0-9]+)')"
    emit "RETURN_HISTORY_FROM_EXPIRED=$(val "$log" 'RETURN_HISTORY_FROM_EXPIRED=([0-9]+)')"
    emit "RETURN_COMPLETED_REJECTED=$(val "$log" 'RETURN_COMPLETED_REJECTED=([0-9]+)')"
    emit "R2_TESTS_EXIT=$tests_exit"
    printf '%s\n' "$guard"
  } > "$tmp_art"

  publish "$art_name" "$tmp_art"
}

# ---------------------------------------------------------------------------
# R3 — gofmt + go build ./... + neighbor targeted regressions
# ---------------------------------------------------------------------------
row_r3() {
  local art_name="R3-build-neighbor.txt"
  local build_log="$ROOT/tmp/verify-$ISSUE-r3-build.log"
  local h_log="$ROOT/tmp/verify-$ISSUE-r3-handlers.log"
  local svc_log="$ROOT/tmp/verify-$ISSUE-r3-services.log"
  local tmp_art="$ROOT/tmp/verify-$ISSUE-r3.txt"

  local files=(
    backend/services/daycalc.go
    backend/services/daycalc_3522_test.go
    backend/services/overdue_deduction_scheduler.go
    backend/services/return_reminder_scheduler.go
    backend/handlers/renewal.go
    backend/handlers/order.go
    backend/handlers/overdue_scheduler_test.go
    backend/handlers/order_return_expired_3522_test.go
  )
  local fmt_out fmt_unformatted
  fmt_out="$(gofmt -l "${files[@]}" 2>&1)"
  fmt_unformatted="$(printf '%s\n' "$fmt_out" | grep -c . || true)"

  local build_rc=0
  run_heavy "$BACKEND" go build ./... > "$build_log" 2>&1 || build_rc=$?

  local h_rc=0 svc_rc=0
  run_heavy "$BACKEND" go test ./handlers -run 'TestLeaseFlow_CompleteLifecycle|TestReturnOrder_2062_Audit|TestOverdueScheduler_' -count=1 -v > "$h_log" 2>&1 || h_rc=$?
  run_heavy "$BACKEND" go test ./services -run 'TestCalculate|TestBusinessDate' -count=1 -v > "$svc_log" 2>&1 || svc_rc=$?

  local h_guard svc_guard h_guard_rc svc_guard_rc
  h_guard="$(gtg_verify_log "$h_log" "r3-handlers" 2>&1)"; h_guard_rc=$?
  svc_guard="$(gtg_verify_log "$svc_log" "r3-services" 2>&1)"; svc_guard_rc=$?

  local neighbor_exit=0
  [ "$h_rc" -eq 0 ] || neighbor_exit=1
  [ "$svc_rc" -eq 0 ] || neighbor_exit=1
  [ "$h_guard_rc" -eq 0 ] || neighbor_exit=1
  [ "$svc_guard_rc" -eq 0 ] || neighbor_exit=1

  {
    printf '%s\n' "$PROV"
    echo "# R3 gofmt + go build ./... + neighbor targeted regressions"
    echo "# gofmt -l changed Go files (unformatted=$fmt_unformatted)"
    echo "# go build ./... (rc=$build_rc)"
    echo "# handlers neighbor tests (rc=$h_rc); services neighbor tests (rc=$svc_rc)"
    emit "GOFMT_UNFORMATTED=$fmt_unformatted"
    emit "GO_BUILD_EXIT=$build_rc"
    emit "NEIGHBOR_TESTS_EXIT=$neighbor_exit"
    printf '%s\n' "$h_guard"
    printf '%s\n' "$svc_guard"
  } > "$tmp_art"

  publish "$art_name" "$tmp_art"
}

row_"$MODE"
exit $?
