#!/usr/bin/env bash
# verify-2880.sh — Evidence Contract executor for #2880 (S4 of #2863).
#
# Usage: bash scripts/verify-2880.sh <r1|r2|r3|r4|r5|r6> [<row> ...]
#
#   r1 → docs/evidence/2880/R1-bind-failures.txt     19 处绑定支 → 400 + 40002 + bindmsg
#   r2 → docs/evidence/2880/R2-business-branches.txt 5 处业务支保修前码 + 逐字文案
#   r3 → docs/evidence/2880/R3-optional-body.txt     2 处可选 body：EOF 保持默认、坏 JSON 被拒
#   r4 → docs/evidence/2880/R4-gate-report.txt       S1 闸门：本单 21 处站点全 OK
#   r5 → docs/evidence/2880/R5-red-green.txt         base 树必红 / 修后必绿 / 闸门自检必红
#   r6 → docs/evidence/2880/R6-regression-build.txt  编译冒烟 + ASCII 闸 + 同族既有用例回归
#
# Artifact first line (provenance):
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# Environment overrides: POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
#   POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_DB=tuneloop_test_2880
#   TMPDIR/GOTMPDIR (default: $HOME/.cache/gobuild-2880 — the repo worktree may sit on
#   a small tmpfs, so scratch must not land there)
#   RED_DIR (default: $HOME/.cache/red-2880 — base-tree checkout for r5)
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="9cf300e42d831a43baba48d8989fe1a624ee905f"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2880
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,22p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-6]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
BASE_REF="${BASE_REF:-$(git merge-base HEAD origin/develop 2>/dev/null || git rev-parse HEAD^)}"

# The 15 files / 21 sites this Issue owns (S4 scope, Accepted Plan §0).
SCOPE_FILES_RE='^(transit_site_admin|transit_route|outbound|pending_order|forwarding_session|invoice|merchant_invoice|quote|warning|instrument_loss|instrument_media|label|audit_log|confirmation_session|face_review)[.]go$'
SCOPE_SITES='transit_site_admin.go:CreateAdminTransitSite
transit_site_admin.go:UpdateAdminTransitSite
transit_site_admin.go:UpdateTransitSiteMemberRole
transit_route.go:CreateTransitRoute
outbound.go:ConfirmOutbound
pending_order.go:CreatePendingOrder
forwarding_session.go:ShipForwardingSession
forwarding_session.go:ReceiveForwardingSession
forwarding_session.go:LastMileForwardingSession
invoice.go:Submit
merchant_invoice.go:Reply
quote.go:SubmitQuote
warning.go:CreateWarning
instrument_loss.go:Register
instrument_loss.go:Restore
instrument_media.go:SetMediaDisplay
label.go:CreateLabel
label.go:MergeLabels
audit_log.go:ExportAuditLogs
confirmation_session.go:Reject
face_review.go:Review'
SCOPE_SITE_COUNT=21

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_${ISSUE}}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_${ISSUE}}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-$ISSUE}"
export GOTMPDIR="${GOTMPDIR:-$TMPDIR}"
RED_DIR="${RED_DIR:-$HOME/.cache/red-$ISSUE}"
mkdir -p "$EDIR" "$ROOT/tmp/evidence-$ISSUE" "$TMPDIR" "$RED_DIR" || exit 2

TEST_R1='^TestBindMigration2880_BindFailure$'
TEST_R2='^TestBindMigration2880_BusinessBranch$'
TEST_R3='^TestBindMigration2880_OptionalBody$'
PINNED_1='TestCreateAdminTransitSiteValidation'
PINNED_2='TestErrorMessages2639'
REGRESSION_MIN=22

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-3600}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

provenance() { printf '# build=%s # commit=%s # dirty=%s' "$BUILD" "$COMMIT" "$(dirty_flag)"; }

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\nGENERATED_AT_HEAD=%s\nFIX_REF=%s\n' "$(git rev-parse HEAD)" "$COMMIT" >> "$artifact"
}

# extract_tokens <log> — pull `TOKEN=VALUE` lines emitted via t.Logf.
extract_tokens() {
  grep -E '[A-Z][A-Za-z0-9_]+=' "$1" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Eq "^$2=$3$" "$1"
}

# metric <report> <NAME> — value of `NAME=<n>` from a scan-bind-code.sh --report run.
metric() {
  sed -n "s/^$2=\([0-9][0-9]*\)$/\1/p" "$1" | head -1
}

# R1: 19 binding branches → 400 + 40002 + bindmsg.
row_r1() {
  local artifact="$EDIR/R1-bind-failures.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  local sub_pass
  sub_pass="$(grep -cE '^    --- PASS: TestBindMigration2880_BindFailure/' "$log")"
  printf 'BIND_SUBTEST_PASS=%s\nGO_TEST_EXIT=%d\n' "${sub_pass:-0}" "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" BIND_CASES 19 || return 1
  token_is "$artifact" BIND_400 19 || return 1
  token_is "$artifact" BIND_40002 19 || return 1
  token_is "$artifact" BIND_MSG_FROM_BINDMSG 19 || return 1
  token_is "$artifact" BIND_ERRTEXT_LEAK 0 || return 1
  token_is "$artifact" BIND_CJK 19 || return 1
  token_is "$artifact" BIND_SUBTESTS_FAIL 0 || return 1
  token_is "$artifact" BIND_SUBTEST_PASS 19 || return 1
  return 0
}

# R2: business branches keep their pre-migration code and verbatim wording.
row_r2() {
  local artifact="$EDIR/R2-business-branches.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R2" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  local sub_pass
  sub_pass="$(grep -cE '^    --- PASS: TestBindMigration2880_BusinessBranch/' "$log")"
  printf 'BIZ_SUBTEST_PASS=%s\nGO_TEST_EXIT=%d\n' "${sub_pass:-0}" "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" BIZ_CASES 5 || return 1
  token_is "$artifact" BIZ_BASELINE_CODE 5 || return 1
  token_is "$artifact" BIZ_40001_KEPT 2 || return 1
  token_is "$artifact" BIZ_40003_KEPT 1 || return 1
  token_is "$artifact" BIZ_BINDMSG_PREFIX 0 || return 1
  token_is "$artifact" BIZ_EXACT_MSG 5 || return 1
  token_is "$artifact" BIZ_SUBTESTS_FAIL 0 || return 1
  token_is "$artifact" BIZ_SUBTEST_PASS 5 || return 1
  return 0
}

# R3: optional bodies — io.EOF keeps the default path, broken JSON is rejected.
row_r3() {
  local artifact="$EDIR/R3-optional-body.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r3.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R3" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" OPT_CASES 2 || return 1
  token_is "$artifact" OPT_EOF_DEFAULT 2 || return 1
  token_is "$artifact" OPT_BAD_JSON_40002 2 || return 1
  token_is "$artifact" OPT_40400_KEPT 2 || return 1
  token_is "$artifact" OPT_SUBTESTS_FAIL 0 || return 1
  return 0
}

# R4: the S1 gate reports every S4 site as OK, with no allowlist and no drift.
row_r4() {
  local artifact="$EDIR/R4-gate-report.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  header "$artifact"
  run_heavy bash scripts/scan-bind-code.sh --report > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"

  local handwritten precondition scope_ok=0 scope_violation=0 scope_missing=0
  local scope_allowlisted delta site line scope_lines=""
  handwritten="$(metric "$log" HANDWRITTEN_BIND_SITES)"
  precondition=0
  [ -n "$handwritten" ] || precondition=1
  # Every owned site must be reported by the gate exactly once.
  while IFS= read -r site; do
    [ -n "$site" ] || continue
    line="$(grep -E "^(OK|VIOLATION|UNRESOLVED|HANDWRITTEN): ${site} " "$log" | head -1)"
    case "$line" in
      OK:*) scope_ok=$((scope_ok + 1)); scope_lines="$scope_lines$line"$'\n' ;;
      "")   scope_missing=$((scope_missing + 1)) ;;
      *)    scope_violation=$((scope_violation + 1)); scope_lines="$scope_lines$line"$'\n' ;;
    esac
  done <<< "$SCOPE_SITES"
  scope_allowlisted="$(metric "$log" HANDWRITTEN_ALLOWLISTED)"
  # DELTA_HANDWRITTEN_OK = baseline anchors (frozen by S1) inside this scope that this run reports OK.
  delta=0
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    if grep -q "^OK: $key " "$log"; then delta=$((delta + 1)); fi
  done < <(awk -F'\t' -v re="$SCOPE_FILES_RE" '
      /^#/ { next }
      NF >= 1 {
        n = split($1, parts, ":")
        if (n != 2) next
        if (parts[1] !~ re) next
        print $1
      }' docs/ops/bind-handwritten-baseline.txt)

  cat >> "$artifact" <<EOF
--- scope lines (15 files / 21 sites)
${scope_lines}
HANDWRITTEN_BIND_SITES=${handwritten:-missing}
SCOPE_SITES=$SCOPE_SITE_COUNT
SCOPE_OK=$scope_ok
SCOPE_VIOLATION=$scope_violation
SCOPE_MISSING=$scope_missing
SCOPE_ALLOWLISTED=${scope_allowlisted:-missing}
DELTA_HANDWRITTEN_OK=$delta
PRECONDITION_FAIL=$precondition
EOF

  [ "$rc" = "0" ] || [ "$rc" = "1" ] || return 1
  token_is "$artifact" PRECONDITION_FAIL 0 || return 1
  token_is "$artifact" SCOPE_OK "$SCOPE_SITE_COUNT" || return 1
  token_is "$artifact" SCOPE_VIOLATION 0 || return 1
  token_is "$artifact" SCOPE_MISSING 0 || return 1
  token_is "$artifact" SCOPE_ALLOWLISTED 0 || return 1
  token_is "$artifact" UNRESOLVED 0 || return 1
  token_is "$artifact" ANCHOR_MISS 0 || return 1
  [ "$delta" -ge "$SCOPE_SITE_COUNT" ] || return 1
  return 0
}

# R5: red-green — the new contract must fail on the pre-fix tree and pass after.
row_r5() {
  local artifact="$EDIR/R5-red-green.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r5.log"
  local red_dir="$RED_DIR"
  header "$artifact"
  local base_full
  base_full="$(git rev-parse "$BASE_REF")"
  printf 'BASE_REF=%s\n' "$base_full" >> "$artifact"
  [ "${#base_full}" = "40" ] || return 1

  rm -rf "$red_dir"; mkdir -p "$red_dir"
  git archive "$base_full" | tar -x -C "$red_dir" || return 1
  cp backend/handlers/bind_migration_2880_test.go "$red_dir/backend/handlers/" || return 1

  local red_rc green_rc
  ( cd "$red_dir/backend" && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log.red" 2>&1
  red_rc=$?
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log.green" 2>&1
  green_rc=$?

  local red_fail decisive
  red_fail="$(grep -cE '^    --- FAIL: TestBindMigration2880_BindFailure/' "$log.red" 2>/dev/null || true)"
  red_fail="${red_fail:-0}"
  decisive=0
  if [ "$red_rc" != "0" ] && [ "$red_fail" -ge 10 ] && [ "$green_rc" = "0" ]; then decisive=1; fi

  run_heavy bash scripts/scan-bind-code.sh --self-test > "$log.selftest" 2>&1
  local selftest_rc=$?
  local self_red
  self_red="$(sed -n 's/^SELF_TEST_HANDWRITTEN_RED=\([0-9][0-9]*\)$/\1/p' "$log.selftest" | head -1)"

  { echo "--- pre-fix tree ($base_full) run (exit=$red_rc, failed subtests=$red_fail)"; tail -30 "$log.red";
    echo "--- fixed tree run (exit=$green_rc)"; tail -5 "$log.green";
    echo "--- gate self-test (exit=$selftest_rc)"; cat "$log.selftest"; } >> "$artifact"
  printf 'RED_EXIT=%d\nRED_FAIL_SUBTESTS=%s\nRED_DECISIVE=%d\nGREEN_EXIT=%d\nSELF_TEST_HANDWRITTEN_RED=%s\nSELFTEST_EXIT=%d\n' \
    "$red_rc" "$red_fail" "$decisive" "$green_rc" "${self_red:-missing}" "$selftest_rc" >> "$artifact"

  [ "$red_rc" != "0" ] || return 1
  [ "$green_rc" = "0" ] || return 1
  [ "$selftest_rc" = "0" ] || return 1
  [ "$decisive" = "1" ] || return 1
  [ "$red_fail" -ge 10 ] || return 1
  [ "$self_red" = "1" ] || return 1
  token_is "$artifact" RED_EXIT 1 || return 1
  token_is "$artifact" RED_DECISIVE 1 || return 1
  token_is "$artifact" GREEN_EXIT 0 || return 1
  token_is "$artifact" SELF_TEST_HANDWRITTEN_RED 1 || return 1
  token_is "$artifact" SELFTEST_EXIT 0 || return 1
  rm -rf "$red_dir"
  return 0
}

# regression_name_re — same-family existing tests + the two pinned gates (F7 / #2639).
regression_name_re() {
  local names
  names="$(ls backend/handlers/*_test.go \
             | grep -E '/(confirmation_session|face_review|forwarding_session|instrument_loss|instrument_media|invoice|merchant_invoice|label|pending_order|quote|outbound|audit_log|warning|transit_site)[A-Za-z0-9_]*_test[.]go$' \
             | xargs -r grep -hoE '^func (Test[A-Za-z0-9_]+)' \
             | sed 's/^func //' | sort -u | paste -sd'|' -)"
  printf '^(%s|%s|%s)$' "${names:-__none__}" "$PINNED_1" "$PINNED_2"
}

# R6: build smoke + ASCII gate + same-family regression (incl. the flipped F7 case and #2639).
row_r6() {
  local artifact="$EDIR/R6-regression-build.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r6.log"
  header "$artifact"

  local re build_rc reg_rc reg_cases reg_fails reg_pinned
  re="$(regression_name_re)"
  ( cd backend && run_heavy go build ./... ) > "$log.build" 2>&1
  build_rc=$?
  run_heavy bash scripts/scan-ascii-messages.sh --check > "$log.ascii" 2>&1
  local ascii_rc=$?
  ( cd backend && run_heavy go test ./handlers -run "$re" -count=1 -v ) > "$log.reg" 2>&1
  reg_rc=$?
  reg_cases="$(grep -cE '^--- PASS: ' "$log.reg" 2>/dev/null || true)"
  reg_cases="${reg_cases:-0}"
  reg_fails="$(grep -cE '^--- FAIL: ' "$log.reg" 2>/dev/null || true)"
  reg_fails="${reg_fails:-0}"
  reg_pinned=0
  if grep -qE "^--- PASS: $PINNED_1 " "$log.reg"; then reg_pinned=$((reg_pinned + 1)); fi
  if grep -qE "^--- PASS: $PINNED_2 " "$log.reg"; then reg_pinned=$((reg_pinned + 1)); fi
  local ascii_new
  ascii_new="$(sed -n 's/^NEW_ASCII=\([0-9][0-9]*\)$/\1/p' "$log.ascii" | head -1)"

  { echo "--- go build ./... (exit=$build_rc)"; tail -3 "$log.build";
    echo "--- scan-ascii-messages.sh --check (exit=$ascii_rc)"; cat "$log.ascii";
    echo "--- same-family regression (exit=$reg_rc, cases=$reg_cases, pinned=$reg_pinned, fails=$reg_fails)";
    grep -E '^--- (PASS|FAIL|SKIP): ' "$log.reg" || true; } >> "$artifact"
  printf 'BUILD_EXIT=%d\nASCII_NEW=%s\nASCII_SCAN_EXIT=%d\nREGRESSION_EXIT=%d\nREGRESSION_CASES=%s\nREGRESSION_PINNED=%d\nREGRESSION_FAILS=%s\n' \
    "$build_rc" "${ascii_new:-missing}" "$ascii_rc" "$reg_rc" "$reg_cases" "$reg_pinned" "$reg_fails" >> "$artifact"

  [ "$build_rc" = "0" ] || return 1
  [ "$ascii_rc" = "0" ] || return 1
  [ "$reg_rc" = "0" ] || return 1
  [ "$ascii_new" = "0" ] || return 1
  [ "$reg_fails" = "0" ] || return 1
  [ "$reg_cases" -ge "$REGRESSION_MIN" ] || return 1
  [ "$reg_pinned" = "2" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" ASCII_NEW 0 || return 1
  token_is "$artifact" ASCII_SCAN_EXIT 0 || return 1
  token_is "$artifact" REGRESSION_EXIT 0 || return 1
  token_is "$artifact" REGRESSION_PINNED 2 || return 1
  token_is "$artifact" REGRESSION_FAILS 0 || return 1
  return 0
}

artifact_for() { # <row>
  case "$1" in
    r1) printf '%s' "$EDIR/R1-bind-failures.txt" ;;
    r2) printf '%s' "$EDIR/R2-business-branches.txt" ;;
    r3) printf '%s' "$EDIR/R3-optional-body.txt" ;;
    r4) printf '%s' "$EDIR/R4-gate-report.txt" ;;
    r5) printf '%s' "$EDIR/R5-red-green.txt" ;;
    r6) printf '%s' "$EDIR/R6-regression-build.txt" ;;
  esac
}

RC=0
for row in "${ROWS[@]}"; do
  if "row_$row"; then
    printf 'RESULT: PASS\n' >> "$(artifact_for "$row")"
    echo "RESULT: PASS ($row)"
  else
    printf 'RESULT: FAIL\n' >> "$(artifact_for "$row")"
    echo "RESULT: FAIL ($row)" >&2
    RC=1
  fi
done
exit "$RC"
