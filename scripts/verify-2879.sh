#!/usr/bin/env bash
# verify-2879.sh — Evidence Contract executor for #2879 (S3 of #2863).
#
# Usage: bash scripts/verify-2879.sh <r1|r2|r3|r4|r5> [<row> ...]
#
#   r1 → docs/evidence/2879/R1-bind-failures.txt       14 处绑定支 → 400 + 40002 + bindmsg（#2951 删除 user.SyncUser 后 15→14）
#   r2 → docs/evidence/2879/R2-business-branches.txt   8 处业务支保基线码 + 中文；
#                                                      RejectInvite 空 body 仍走业务流
#   r3 → docs/evidence/2879/R3-gate-report.txt         S1 闸门：本族 8 文件站点全 OK
#   r4 → docs/evidence/2879/R4-red-green.txt           base 树必红 / 修后必绿 / 闸门自检必红
#   r5 → docs/evidence/2879/R5-regression-build.txt    编译冒烟 + ASCII 闸 + 同族既有用例回归
#
# Artifact first line (provenance):
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# Environment overrides: POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
#   POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_DB=tuneloop_test_2879
#   TMPDIR (default: ${HOME}/.cache/gobuild-2879 — the repo may sit on a small
#   tmpfs, so scratch must not land there)
#   RED_DIR (default: ${HOME}/.cache/red-2879 — base-tree checkout for r4)
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="24612fb36a6e262c87dd3b7454ccba1c3b9c9aa2"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2879
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,24p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1|r2|r3|r4|r5> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
BASE_REF="${BASE_REF:-$(git merge-base HEAD origin/develop 2>/dev/null || git rev-parse HEAD^)}"

# The 8 files this Issue owns (S3 scope).
SCOPE_FILES_RE='^(user|user_change_password|client_error|smtp_config|member_invite_2114|staff_invite|user_staff|technician_profile)[.]go$'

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

TEST_R1='^TestBindMigration2879_BindFailure$'
TEST_R2='^TestBindMigration2879_(BusinessBranch|RejectInviteOptionalBody)$'
REGRESSION_RE='^(TestMemberInvite2114_|TestTechnicianProfile_|TestClientError_|TestResetPassword|TestNeighborPathsNoNilUUID_2527)'
REGRESSION_MIN=20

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

# R1: 14 binding branches → 400 + 40002 + bindmsg (#2951: the unrouted user.SyncUser site was deleted).
row_r1() {
  local artifact="$EDIR/R1-bind-failures.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" BIND_CASES 14 || return 1
  token_is "$artifact" BIND_400 14 || return 1
  token_is "$artifact" BIND_40002 14 || return 1
  token_is "$artifact" BIND_MSG_FROM_BINDMSG 14 || return 1
  token_is "$artifact" BIND_ERRTEXT_LEAK 0 || return 1
  token_is "$artifact" BIND_CJK 14 || return 1
  token_is "$artifact" BIND_SUBTESTS_FAIL 0 || return 1
  return 0
}

# R2: business branches keep their pre-migration code + Chinese wording.
row_r2() {
  local artifact="$EDIR/R2-business-branches.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R2" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  token_is "$artifact" BIZ_CASES 8 || return 1
  token_is "$artifact" BIZ_BASELINE_CODE 8 || return 1
  token_is "$artifact" BIZ_BINDMSG_PREFIX 0 || return 1
  token_is "$artifact" BIZ_CJK 8 || return 1
  token_is "$artifact" BIZ_SUBTESTS_FAIL 0 || return 1
  token_is "$artifact" REJECT_EMPTY_BODY_BIZ 1 || return 1
  return 0
}

# R3: the S1 gate reports every S3 site as OK, with no allowlist and no drift.
row_r3() {
  local artifact="$EDIR/R3-gate-report.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r3.log"
  header "$artifact"
  run_heavy bash scripts/scan-bind-code.sh --report > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"

  local handwritten gate_missing scope_ok scope_violation scope_allowlisted unresolved anchor_miss delta
  handwritten="$(metric "$log" HANDWRITTEN_BIND_SITES)"
  gate_missing=0
  [ -n "$handwritten" ] || gate_missing=1
  scope_ok="$(awk -F: '/^OK: /{f=$2; sub(/:.*/,"",f); gsub(/ /,"",f); if (f ~ /^(user|user_change_password|client_error|smtp_config|member_invite_2114|staff_invite|user_staff|technician_profile)\.go$/) c++} END{print c+0}' "$log")"
  scope_violation="$(awk -F: '/^(VIOLATION|HANDWRITTEN): /{f=$2; sub(/:.*/,"",f); gsub(/ /,"",f); if (f ~ /^(user|user_change_password|client_error|smtp_config|member_invite_2114|staff_invite|user_staff|technician_profile)\.go$/) c++} END{print c+0}' "$log")"
  scope_allowlisted="$(metric "$log" HANDWRITTEN_ALLOWLISTED)"
  unresolved="$(metric "$log" UNRESOLVED)"
  anchor_miss="$(metric "$log" ANCHOR_MISS)"
  # DELTA_HANDWRITTEN_OK = baseline anchors (frozen by S1) that this run reports OK.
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
--- scope lines (8 files)
$(grep -E "^(OK|VIOLATION|HANDWRITTEN): (user|user_change_password|client_error|smtp_config|member_invite_2114|staff_invite|user_staff|technician_profile)\.go" "$log" || true)
HANDWRITTEN_BIND_SITES=${handwritten:-missing}
SCOPE_OK=$scope_ok
SCOPE_VIOLATION=$scope_violation
SCOPE_ALLOWLISTED=${scope_allowlisted:-missing}
UNRESOLVED=${unresolved:-missing}
ANCHOR_MISS=${anchor_miss:-missing}
DELTA_HANDWRITTEN_OK=$delta
GATE_METRICS_MISSING=$gate_missing
EOF

  [ "$rc" = "0" ] || [ "$rc" = "1" ] || return 1
  token_is "$artifact" GATE_METRICS_MISSING 0 || return 1
  token_is "$artifact" HANDWRITTEN_BIND_SITES 87 || return 1
  token_is "$artifact" SCOPE_VIOLATION 0 || return 1
  token_is "$artifact" SCOPE_ALLOWLISTED 0 || return 1
  token_is "$artifact" UNRESOLVED 0 || return 1
  token_is "$artifact" ANCHOR_MISS 0 || return 1
  token_is "$artifact" DELTA_HANDWRITTEN_OK 14 || return 1
  [ "$scope_ok" -ge 20 ] || return 1
  return 0
}

# R4: red-green — the new contract must fail on the pre-fix tree, pass after.
row_r4() {
  local artifact="$EDIR/R4-red-green.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  local red_dir="$RED_DIR"
  header "$artifact"
  local base_full
  base_full="$(git rev-parse "$BASE_REF")"
  printf 'BASE_REF=%s\n' "$base_full" >> "$artifact"
  [ "${#base_full}" = "40" ] || return 1

  rm -rf "$red_dir"; mkdir -p "$red_dir"
  git archive "$base_full" | tar -x -C "$red_dir" || return 1
  cp backend/handlers/bind_migration_2879_test.go "$red_dir/backend/handlers/" || return 1

  local red_rc green_rc
  ( cd "$red_dir/backend" && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log.red" 2>&1
  red_rc=$?
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log.green" 2>&1
  green_rc=$?

  local red_fail decisive
  red_fail="$(grep -cE '^    --- FAIL: TestBindMigration2879_BindFailure/' "$log.red" 2>/dev/null || true)"
  red_fail="${red_fail:-0}"
  decisive=0
  if [ "$red_rc" != "0" ] && [ "$red_fail" -ge 10 ] && [ "$green_rc" = "0" ]; then decisive=1; fi

  run_heavy bash scripts/scan-bind-code.sh --self-test > "$log.selftest" 2>&1
  local selftest_rc=$?
  local self_red
  self_red="$(sed -n 's/^SELF_TEST_HANDWRITTEN_RED=\([0-9][0-9]*\)$/\1/p' "$log.selftest" | head -1)"

  { echo "--- pre-fix tree ($base_full) run (exit=$red_rc, failed subtests=$red_fail)"; tail -25 "$log.red";
    echo "--- fixed tree run (exit=$green_rc)"; tail -5 "$log.green";
    echo "--- gate self-test (exit=$selftest_rc)"; cat "$log.selftest"; } >> "$artifact"
  printf 'RED_EXIT=%d\nRED_FAIL_SUBTESTS=%s\nRED_DECISIVE=%d\nREDGREEN_DECISIVE=%d\nGREEN_EXIT=%d\nSELF_TEST_HANDWRITTEN_RED=%s\nSELFTEST_EXIT=%d\n' \
    "$red_rc" "$red_fail" "$decisive" "$decisive" "$green_rc" "${self_red:-missing}" "$selftest_rc" >> "$artifact"

  [ "$red_rc" != "0" ] || return 1
  [ "$green_rc" = "0" ] || return 1
  [ "$selftest_rc" = "0" ] || return 1
  [ "$decisive" = "1" ] || return 1
  [ "$red_fail" -ge 10 ] || return 1
  [ "$self_red" = "1" ] || return 1
  token_is "$artifact" RED_EXIT 1 || return 1
  token_is "$artifact" REDGREEN_DECISIVE 1 || return 1
  token_is "$artifact" GREEN_EXIT 0 || return 1
  token_is "$artifact" SELF_TEST_HANDWRITTEN_RED 1 || return 1
  token_is "$artifact" SELFTEST_EXIT 0 || return 1
  rm -rf "$red_dir"
  return 0
}

# R5: build smoke + ASCII gate + same-family regression.
row_r5() {
  local artifact="$EDIR/R5-regression-build.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r5.log"
  header "$artifact"

  local build_rc ascii_rc reg_rc reg_cases reg_fails
  ( cd backend && run_heavy go build ./... ) > "$log.build" 2>&1
  build_rc=$?
  run_heavy bash scripts/scan-ascii-messages.sh --check > "$log.ascii" 2>&1
  ascii_rc=$?
  ( cd backend && run_heavy go test ./handlers -run "$REGRESSION_RE" -count=1 -v ) > "$log.reg" 2>&1
  reg_rc=$?
  reg_cases="$(grep -cE '^--- PASS: ' "$log.reg" 2>/dev/null || true)"
  reg_cases="${reg_cases:-0}"
  reg_fails="$(grep -cE '^--- FAIL: ' "$log.reg" 2>/dev/null || true)"
  reg_fails="${reg_fails:-0}"
  local ascii_new ascii_scan_exit
  ascii_new="$(sed -n 's/^NEW_ASCII=\([0-9][0-9]*\)$/\1/p' "$log.ascii" | head -1)"

  { echo "--- go build ./... (exit=$build_rc)"; tail -3 "$log.build";
    echo "--- scan-ascii-messages.sh --check (exit=$ascii_rc)"; cat "$log.ascii";
    echo "--- same-family regression (exit=$reg_rc, cases=$reg_cases, fails=$reg_fails)";
    grep -E '^--- (PASS|FAIL): ' "$log.reg" || true; } >> "$artifact"
  printf 'BUILD_EXIT=%d\nASCII_NEW=%s\nASCII_SCAN_EXIT=%d\nREGRESSION_EXIT=%d\nREGRESSION_CASES=%s\nREGRESSION_FAILS=%s\n' \
    "$build_rc" "${ascii_new:-missing}" "$ascii_rc" "$reg_rc" "$reg_cases" "$reg_fails" >> "$artifact"

  [ "$build_rc" = "0" ] || return 1
  [ "$ascii_rc" = "0" ] || return 1
  [ "$reg_rc" = "0" ] || return 1
  [ "$ascii_new" = "0" ] || return 1
  [ "$reg_fails" = "0" ] || return 1
  [ "$reg_cases" -ge "$REGRESSION_MIN" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" ASCII_NEW 0 || return 1
  token_is "$artifact" ASCII_SCAN_EXIT 0 || return 1
  token_is "$artifact" REGRESSION_EXIT 0 || return 1
  token_is "$artifact" REGRESSION_FAILS 0 || return 1
  return 0
}

RC=0
for row in "${ROWS[@]}"; do
  if "row_$row"; then
    echo "RESULT: PASS ($row)"
  else
    echo "RESULT: FAIL ($row)" >&2
    RC=1
  fi
done
exit "$RC"
