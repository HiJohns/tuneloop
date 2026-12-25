#!/usr/bin/env bash
# wait-confirm-daemon.sh — waitForConfirm backlog trigger → unified prerelease
#
# Trigger conditions (unchanged):
#   1) open `status:waitForConfirm` count > WAIT_CONFIRM_MIN_COUNT (default 5);
#   2) oldest waitForConfirm updatedAt >= WAIT_CONFIRM_MAX_WAIT_MIN minutes (default 10).
#
# All release work (git fetch/worktree/build/deploy/weapp/health/dashboard/ready/
# testplan) now lives in the single shared implementation
# `scripts/prerelease.sh --apply --source daemon`, which also serializes with
# manual `/prerelease` and `/release` via the same release mutex + host heavy lock.
# This script only owns scheduling: quiet hours, cooldown, trigger and its state.
#
# Usage:
#   scripts/wait-confirm-daemon.sh            # dry-run (default, no writes)
#   scripts/wait-confirm-daemon.sh --apply    # actually trigger prerelease
#   scripts/wait-confirm-daemon.sh --force    # ignore cooldown
#
# Env:
#   WAIT_CONFIRM_STATE_DIR       state/log dir (default ~/.local/state/opencode/wait-confirm)
#   WAIT_CONFIRM_MIN_COUNT       backlog count threshold (default 5)
#   WAIT_CONFIRM_MAX_WAIT_MIN    oldest wait threshold minutes (default 10)
#   WAIT_CONFIRM_COOLDOWN_MIN    min interval between automatic triggers (default 20)
#   WAIT_CONFIRM_FAILURE_COOLDOWN_MIN min retry interval after a failed prerelease (default 5)
#   WAIT_CONFIRM_QUIET_WINDOWS   peak quiet windows (default 09:00-12:00,14:00-18:00)
#   WAIT_CONFIRM_QUIET_TZ        quiet timezone (default Asia/Shanghai)
#   WAIT_CONFIRM_IGNORE_QUIET    1 = ignore quiet policy (default 0)
#   PRERELEASE_BIN               shared prerelease entry (default scripts/prerelease.sh)
#   GH_BIN                       default gh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT" || exit 2

MODE="dry-run"
FORCE=0
for arg in "$@"; do
  case "$arg" in
    --apply) MODE="apply" ;;
    --dry-run) MODE="dry-run" ;;
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "ERROR: unknown arg: $arg" >&2; exit 2 ;;
  esac
done

GH_BIN="${GH_BIN:-gh}"
PRERELEASE_BIN="${PRERELEASE_BIN:-$REPO_ROOT/scripts/prerelease.sh}"
STATE_DIR="${WAIT_CONFIRM_STATE_DIR:-$HOME/.local/state/opencode/wait-confirm}"
MIN_COUNT="${WAIT_CONFIRM_MIN_COUNT:-5}"
MAX_WAIT_MIN="${WAIT_CONFIRM_MAX_WAIT_MIN:-10}"
COOLDOWN_MIN="${WAIT_CONFIRM_COOLDOWN_MIN:-20}"
FAILURE_COOLDOWN_MIN="${WAIT_CONFIRM_FAILURE_COOLDOWN_MIN:-5}"
QUIET_WINDOWS="${WAIT_CONFIRM_QUIET_WINDOWS:-09:00-12:00,14:00-18:00}"
QUIET_TZ="${WAIT_CONFIRM_QUIET_TZ:-Asia/Shanghai}"
IGNORE_QUIET="${WAIT_CONFIRM_IGNORE_QUIET:-0}"

mkdir -p "$STATE_DIR" || exit 2
LOG="$STATE_DIR/daemon.log"
STATE="$STATE_DIR/state.json"

log() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$LOG" >&2; }
die() { log "ABORT: $*"; exit 2; }

# Prevent overlapping cron runs (manual runs are serialized inside prerelease.sh).
exec 9>"$STATE_DIR/lock" || die "cannot open lock"
flock -n 9 || { log "SKIP:locked"; exit 0; }

# Peak-hour silence policy: applies to automatic (cron) triggers only; an
# explicit manual `/prerelease` does not call this daemon.
if [ "$IGNORE_QUIET" != "1" ]; then
  now_hm="$(TZ="$QUIET_TZ" date +%H:%M)"
  dow="$(TZ="$QUIET_TZ" date +%u)"
  if [ "$dow" -le 5 ]; then
    IFS=',' read -r -a windows <<<"$QUIET_WINDOWS"
    for w in "${windows[@]:-}"; do
      [ -n "$w" ] || continue
      start="${w%%-*}"; end="${w##*-}"
      if [[ "$now_hm" > "$start" || "$now_hm" == "$start" ]] && [[ "$now_hm" < "$end" ]]; then
        log "SKIP:quiet now=$now_hm ($QUIET_TZ) window=$w"
        exit 0
      fi
    done
  fi
fi

# ---- 1) Collect waitForConfirm backlog ----
issues_json="$("$GH_BIN" issue list --state open --label status:waitForConfirm --limit 500 \
  --json number,updatedAt,title 2>/dev/null)" || die "gh issue list failed"
count="$(jq 'length' <<<"$issues_json")"
oldest="$(jq -r 'sort_by(.updatedAt) | .[0].updatedAt // empty' <<<"$issues_json")"
age_min=0
if [ -n "$oldest" ]; then
  oldest_epoch="$(date -d "$oldest" +%s 2>/dev/null || echo 0)"
  [ "$oldest_epoch" -gt 0 ] && age_min=$(( ( $(date +%s) - oldest_epoch ) / 60 ))
fi
trigger=0
[ "$count" -gt "$MIN_COUNT" ] && trigger=1
[ "$count" -ge 1 ] && [ "$age_min" -ge "$MAX_WAIT_MIN" ] && trigger=1
if [ "$trigger" -eq 0 ] && [ "$count" -eq 0 ]; then exit 0; fi
log "count=$count oldest_age_min=$age_min trigger=$trigger mode=$MODE"
[ "$trigger" -eq 1 ] || exit 0

# ---- 2) Cooldown ----
if [ "$FORCE" != "1" ] && [ -f "$STATE" ]; then
  last_epoch="$(jq -r '.released_at_epoch // 0' "$STATE" 2>/dev/null || echo 0)"
  [ "$last_epoch" -gt 0 ] || last_epoch=0
  since=$(( ( $(date +%s) - last_epoch ) / 60 ))
  if [ "$last_epoch" -gt 0 ] && [ "$since" -lt "$COOLDOWN_MIN" ]; then
    log "SKIP:cooldown since=${since}m < ${COOLDOWN_MIN}m"
    exit 0
  fi
  fail_epoch="$(jq -r '.last_failure_epoch // 0' "$STATE" 2>/dev/null || echo 0)"
  [ "$fail_epoch" -gt 0 ] || fail_epoch=0
  since_fail=$(( ( $(date +%s) - fail_epoch ) / 60 ))
  if [ "$fail_epoch" -gt 0 ] && [ "$since_fail" -lt "$FAILURE_COOLDOWN_MIN" ]; then
    log "SKIP:failure-cooldown since=${since_fail}m < ${FAILURE_COOLDOWN_MIN}m"
    exit 0
  fi
fi

[ -f "$PRERELEASE_BIN" ] || die "shared prerelease entry missing: $PRERELEASE_BIN"

if [ "$MODE" = "dry-run" ]; then
  out="$(bash "$PRERELEASE_BIN" --dry-run --source daemon 2>&1)"; rc=$?
  printf '%s\n' "$out" | tee -a "$LOG" >&2
  log "DRY_RUN rc=$rc"
  exit "$rc"
fi

# ---- 3) Trigger the shared prerelease implementation ----
out="$(bash "$PRERELEASE_BIN" --apply --source daemon 2>&1)"; rc=$?
printf '%s\n' "$out" | tee -a "$LOG" >&2
if [ "$rc" = "75" ]; then
  log "SKIP:locked (manual prerelease/release in progress)"
  exit 0
fi
if [ "$rc" != "0" ]; then
  [ -f "$STATE" ] || echo '{}' > "$STATE"
  jq --argjson at "$(date +%s)" --argjson rc "$rc"     '. + {last_failure_epoch:$at, last_failure_rc:$rc}' "$STATE" >"$STATE.tmp" 2>/dev/null \
    && mv "$STATE.tmp" "$STATE" || rm -f "$STATE.tmp"
  log "FAIL:prerelease rc=$rc (see log above / repo tmp/release); cooldown=${FAILURE_COOLDOWN_MIN}m"
  exit 2
fi

released_version="$(printf '%s\n' "$out" | sed -n 's/^TARGET_VERSION=//p' | tail -1)"
released_build="$(printf '%s\n' "$out" | sed -n 's/^SERVER_BUILD=//p' | tail -1)"
weapp_archive="$(printf '%s\n' "$out" | sed -n 's/^WEAPP_ARCHIVE=//p' | tail -1)"
result_mode="$(printf '%s\n' "$out" | sed -n 's/^MODE=//p' | tail -1)"
jq -n --argjson at "$(date +%s)" --arg ver "$released_version" --arg build "$released_build" \
  --arg weapp "$weapp_archive" --arg mode "$result_mode" --argjson cnt "$count" \
  '{released_at_epoch:$at, version:$ver, build:$build, weapp:$weapp, mode:$mode, waiters:$cnt}' >"$STATE"
log "DONE: mode=${result_mode:-unknown} version=${released_version:-none} build=${released_build:-none} weapp=${weapp_archive:-none} waiters_before=$count"
