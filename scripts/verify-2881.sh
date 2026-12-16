#!/usr/bin/env bash
# verify-2881.sh — Evidence Contract executor for #2881 (S5 of #2863).
#
# Usage: bash scripts/verify-2881.sh <r1|r2|r3|r4|r5|r6> [<row> ...]
#
#   r1 → docs/evidence/2881/R1-bind-failures.txt     28 处绑定支 → 400 + 40002 + bindmsg
#   r2 → docs/evidence/2881/R2-business-branches.txt 8 处混合支业务侧保持修前码 + 中文
#   r3 → docs/evidence/2881/R3-optional-body.txt     5 处可选 body：空 body 保默认 / 坏 JSON 拒绝
#   r4 → docs/evidence/2881/R4-gate-report.txt       S1 闸门：本单 10 文件站点全 OK、无 allowlist
#   r5 → docs/evidence/2881/R5-red-green.txt         base 树必红 / 修后必绿 / 闸门自检必红
#   r6 → docs/evidence/2881/R6-regression-build.txt  编译冒烟 + ASCII 闸 + 上游 verify 复核 + 同族回归
#
# Artifact first line (provenance):
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# Last line: `RESULT: PASS` / `RESULT: FAIL`.
#
# Environment overrides: POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
#   POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_DB=tuneloop_test_2881
#   TMPDIR (default: ${HOME}/.cache/gobuild-2881 — the repo may sit on a small
#   tmpfs, so scratch must not land there)
#   RED_DIR (default: ${HOME}/.cache/red-2881 — base-tree checkout for r5)
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="ad7b0642489ea89f8bc3f0994157a5ef6aa146d8"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2881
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

# The 10 handler files this Issue owns (S5 scope).
SCOPE_FILES_RE='^(repair_service|order|transit_order|user_rental|auth|wechat_bind|assessment|settings|user_settlement|public)[.]go$'
SCOPE_MIN=33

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

TEST_R1='^TestBindMigration2881_BindFailure$'
TEST_R2='^TestBindMigration2881_BusinessBranch$'
TEST_R3='^TestBindMigration2881_OptionalBody$'
# TestCreateRentalOrder is excluded on purpose: #2964's staff-context gate rejects
# the tenant/org context that test injects, so it is already red on the base tree
# (proved by REGRESSION_BASELINE_RED below). Fixing that test is #2964's contract,
# not this Issue's.
REGRESSION_RE='^(TestRepairService|TestTransitOrder|TestUserRental|TestWxLogin|TestAuthCallback|TestWechatBind|TestAssessment|TestSubmitAssessment|TestSettings|TestUpsertSetting|TestConfirmSettlement|TestHomeMenuConfig|TestPayOrder|TestReturnOrder|TestStaffCancelOrder|TestAdminUpdateOrder)'
REGRESSION_MIN=20
REGRESSION_BASELINE_CASE='^TestCreateRentalOrder$'
BASE_TREE_DIR="${BASE_TREE_DIR:-$HOME/.cache/base-$ISSUE}"

# Upstream message-copy verify scripts still hold, except the rows this Issue
# provably moves: removing an English exempt literal from a handler shifts the
# AFTER counters. Each entry is <script>:<TOKEN>=<actual-expected>; anything not
# registered here keeps UPSTREAM_VERIFY_OK=0 (no silent drift).
UPSTREAM_SCRIPTS=(2797 2798 2799 2827)
UPSTREAM_DRIFT=(
  # transit_order.go "tracking number required" + order.go "invalid request" left the P2-1 batch
  "verify-2797.sh:AFTER_UNIQUE=-2"
  "verify-2797.sh:AFTER_OCC=-2"
  # auth.go "invalid request body" left the P2-2 batch
  "verify-2798.sh:AFTER_UNIQUE=-1"
  "verify-2798.sh:AFTER_OCC=-1"
)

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

# R1: 28 binding branches → 400 + 40002 + bindmsg.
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
  token_is "$artifact" BIND_CASES 28 || return 1
  token_is "$artifact" BIND_400 28 || return 1
  token_is "$artifact" BIND_40002 28 || return 1
  token_is "$artifact" BIND_MSG_FROM_BINDMSG 28 || return 1
  token_is "$artifact" BIND_ERRTEXT_LEAK 0 || return 1
  token_is "$artifact" BIND_CJK 28 || return 1
  token_is "$artifact" BIND_SUBTESTS_FAIL 0 || return 1
  return 0
}

# R2: 8 mixed sites keep their business branch (code + Chinese wording).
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
  token_is "$artifact" BIZ_40001_KEPT 2 || return 1
  token_is "$artifact" BIZ_BINDMSG_PREFIX 0 || return 1
  token_is "$artifact" BIZ_CJK 8 || return 1
  token_is "$artifact" BIZ_SUBTESTS_FAIL 0 || return 1
  return 0
}

# R3: 5 optional bodies — absent body keeps the default, malformed body is rejected.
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
  token_is "$artifact" OPT_CASES 5 || return 1
  token_is "$artifact" OPT_EOF_DEFAULT 5 || return 1
  token_is "$artifact" OPT_BAD_JSON_40002 5 || return 1
  token_is "$artifact" OPT_BINDMSG_CJK 5 || return 1
  token_is "$artifact" OPT_SUBTESTS_FAIL 0 || return 1
  return 0
}

# R4: the S1 gate reports every S5 site as OK, with no allowlist and no drift.
row_r4() {
  local artifact="$EDIR/R4-gate-report.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  header "$artifact"
  run_heavy bash scripts/scan-bind-code.sh --report > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"

  local handwritten scope_ok scope_sites scope_violation scope_allowlisted unresolved anchor_miss delta precondition=0
  handwritten="$(metric "$log" HANDWRITTEN_BIND_SITES)"
  [ -n "$handwritten" ] || precondition=1
  scope_ok="$(awk -F: '/^OK: /{f=$2; sub(/:.*/,"",f); gsub(/ /,"",f); if (f ~ /^(repair_service|order|transit_order|user_rental|auth|wechat_bind|assessment|settings|user_settlement|public)[.]go$/) c++} END{print c+0}' "$log")"
  scope_violation="$(awk -F: '/^(VIOLATION|HANDWRITTEN): /{f=$2; sub(/:.*/,"",f); gsub(/ /,"",f); if (f ~ /^(repair_service|order|transit_order|user_rental|auth|wechat_bind|assessment|settings|user_settlement|public)[.]go$/) c++} END{print c+0}' "$log")"
  scope_sites=$((scope_ok + scope_violation))
  scope_allowlisted="$(metric "$log" HANDWRITTEN_ALLOWLISTED)"
  unresolved="$(metric "$log" UNRESOLVED)"
  anchor_miss="$(metric "$log" ANCHOR_MISS)"
  # DELTA_HANDWRITTEN_OK = frozen S1 baseline anchors in these 10 files that now report OK.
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
--- scope lines (10 files)
$(grep -E "^(OK|VIOLATION|HANDWRITTEN): (repair_service|order|transit_order|user_rental|auth|wechat_bind|assessment|settings|user_settlement|public)\.go" "$log" || true)
HANDWRITTEN_BIND_SITES=${handwritten:-missing}
SCOPE_SITES=$scope_sites
SCOPE_OK=$scope_ok
SCOPE_VIOLATION=$scope_violation
SCOPE_ALLOWLISTED=${scope_allowlisted:-missing}
UNRESOLVED=${unresolved:-missing}
ANCHOR_MISS=${anchor_miss:-missing}
DELTA_HANDWRITTEN_OK=$delta
PRECONDITION_FAIL=$precondition
EOF

  [ "$rc" = "0" ] || [ "$rc" = "1" ] || return 1
  token_is "$artifact" PRECONDITION_FAIL 0 || return 1
  token_is "$artifact" SCOPE_VIOLATION 0 || return 1
  token_is "$artifact" SCOPE_ALLOWLISTED 0 || return 1
  token_is "$artifact" UNRESOLVED 0 || return 1
  token_is "$artifact" ANCHOR_MISS 0 || return 1
  [ "$scope_sites" -ge "$SCOPE_MIN" ] || return 1
  [ "$scope_ok" -ge "$SCOPE_MIN" ] || return 1
  [ "$delta" -ge "$SCOPE_MIN" ] || return 1
  return 0
}

# R5: red-green — the new contract must fail on the pre-fix tree, pass after.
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
  cp backend/handlers/bind_migration_2881_test.go "$red_dir/backend/handlers/" || return 1

  local red_rc green_rc
  ( cd "$red_dir/backend" && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log.red" 2>&1
  red_rc=$?
  ( cd backend && run_heavy go test ./handlers -run "$TEST_R1" -count=1 -v ) > "$log.green" 2>&1
  green_rc=$?

  local red_fail decisive
  red_fail="$(grep -cE '^    --- FAIL: TestBindMigration2881_BindFailure/' "$log.red" 2>/dev/null || true)"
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

# upstream_verify <log> — run the four upstream message-copy verify rows; a
# failure is accepted only when the exact (script, token, delta) is registered
# in UPSTREAM_DRIFT. Anything else keeps UPSTREAM_VERIFY_OK=0.
upstream_verify() {
  local log="$1" script name rc unregistered=0 registered=0 ok=0
  : > "$log"
  # The upstream executors rewrite their own committed evidence files; keep this
  # Issue's tree clean by restoring exactly those paths afterwards.
  local side_effects=() path
  while IFS= read -r path; do
    [ -n "$path" ] && side_effects+=("$path")
  done < <(git ls-files 'docs/evidence/2797/*' 'docs/evidence/2798/*' 'docs/evidence/2799/*' 'docs/evidence/2827/*')
  for name in "${UPSTREAM_SCRIPTS[@]}"; do
    script="scripts/verify-$name.sh"
    if [ ! -f "$script" ]; then
      echo "UPSTREAM $script: MISSING" >> "$log"
      unregistered=$((unregistered + 1))
      continue
    fi
    bash "$script" r1 > "$log.$name" 2>&1
    rc=$?
    echo "UPSTREAM verify-$name.sh r1: exit=$rc" >> "$log"
    grep -E '^ASSERT .* FAIL' "$log.$name" >> "$log" || true
    grep -E '^RESULT: ' "$log.$name" | tail -1 | sed "s/^/UPSTREAM verify-$name.sh /" >> "$log" || true
    if [ "$rc" = "0" ]; then
      ok=$((ok + 1))
      continue
    fi
    local line token actual expected diff drift hit
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      token="$(printf '%s' "$line" | sed -nE 's/^ASSERT ([A-Z0-9_]+)=.*/\1/p')"
      actual="$(printf '%s' "$line" | sed -nE 's/^ASSERT [A-Z0-9_]+=([0-9-]+).*/\1/p')"
      expected="$(printf '%s' "$line" | sed -nE 's/.*expected=([0-9-]+).*/\1/p')"
      [ -n "$token" ] || continue
      if [ -z "$expected" ]; then
        echo "UPSTREAM_UNREGISTERED: verify-$name.sh:$token (no expected)" >> "$log"
        unregistered=$((unregistered + 1))
        continue
      fi
      diff=$((actual - expected))
      hit=0
      for drift in "${UPSTREAM_DRIFT[@]}"; do
        if [ "$drift" = "verify-$name.sh:$token=$diff" ]; then
          hit=1
          break
        fi
      done
      if [ "$hit" = "1" ]; then
        echo "UPSTREAM_REGISTERED_DRIFT: verify-$name.sh:$token delta=$diff" >> "$log"
        registered=$((registered + 1))
      else
        echo "UPSTREAM_UNREGISTERED: verify-$name.sh:$token delta=$diff" >> "$log"
        unregistered=$((unregistered + 1))
      fi
    done < <(grep -E '^ASSERT .* FAIL' "$log.$name" || true)
  done
  if [ "${#side_effects[@]}" -gt 0 ]; then
    git checkout -- "${side_effects[@]}" 2>/dev/null || true
  fi
  printf 'UPSTREAM_SCRIPTS_OK=%d\nUPSTREAM_REGISTERED_DRIFT=%d\nUPSTREAM_UNREGISTERED=%d\n' \
    "$ok" "$registered" "$unregistered" >> "$log"
  [ "$unregistered" = "0" ] || return 1
  [ $((ok + registered)) -ge 1 ] || return 1
  return 0
}

# R6: build smoke + ASCII gate + upstream verify recheck + same-family regression.
row_r6() {
  local artifact="$EDIR/R6-regression-build.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r6.log"
  header "$artifact"

  local build_rc ascii_rc reg_rc reg_cases reg_fails upstream_rc upstream_ok
  ( cd backend && run_heavy go build ./... ) > "$log.build" 2>&1
  build_rc=$?
  run_heavy bash scripts/scan-ascii-messages.sh --check > "$log.ascii" 2>&1
  ascii_rc=$?
  if upstream_verify "$log.upstream"; then upstream_rc=0; else upstream_rc=1; fi
  upstream_ok="$(sed -n 's/^UPSTREAM_UNREGISTERED=\([0-9][0-9]*\)$/\1/p' "$log.upstream" | head -1)"
  ( cd backend && run_heavy go test ./handlers -run "$REGRESSION_RE" -count=1 -v ) > "$log.reg" 2>&1
  reg_rc=$?
  reg_cases="$(grep -cE '^--- PASS: ' "$log.reg" 2>/dev/null || true)"
  reg_cases="${reg_cases:-0}"
  reg_fails="$(grep -cE '^--- FAIL: ' "$log.reg" 2>/dev/null || true)"
  reg_fails="${reg_fails:-0}"
  local ascii_new
  ascii_new="$(sed -n 's/^NEW_ASCII=\([0-9][0-9]*\)$/\1/p' "$log.ascii" | head -1)"

  # The excluded case must be red on the base tree too, otherwise the exclusion
  # would be masking a regression this Issue introduced.
  local base_full base_rc baseline_red=0
  base_full="$(git rev-parse "$BASE_REF")"
  rm -rf "$BASE_TREE_DIR"; mkdir -p "$BASE_TREE_DIR"
  if git archive "$base_full" | tar -x -C "$BASE_TREE_DIR"; then
    ( cd "$BASE_TREE_DIR/backend" && run_heavy go test ./handlers -run "$REGRESSION_BASELINE_CASE" -count=1 ) > "$log.baseline" 2>&1
    base_rc=$?
    [ "$base_rc" != "0" ] && baseline_red=1
  else
    base_rc=1
    echo "BASE_TREE_EXPORT_FAILED" > "$log.baseline"
  fi
  rm -rf "$BASE_TREE_DIR"

  { echo "--- go build ./... (exit=$build_rc)"; tail -3 "$log.build";
    echo "--- scan-ascii-messages.sh --check (exit=$ascii_rc)"; cat "$log.ascii";
    echo "--- upstream verify recheck (exit=$upstream_rc)"; cat "$log.upstream";
    echo "--- same-family regression (exit=$reg_rc, cases=$reg_cases, fails=$reg_fails)";
    grep -E '^--- (PASS|FAIL|SKIP): ' "$log.reg" || true;
    echo "--- excluded baseline-red case $REGRESSION_BASELINE_CASE on base $base_full (exit=$base_rc)";
    tail -6 "$log.baseline"; } >> "$artifact"
  printf 'BUILD_EXIT=%d\nASCII_NEW=%s\nASCII_SCAN_EXIT=%d\nUPSTREAM_VERIFY_OK=%d\nUPSTREAM_UNREGISTERED=%s\nREGRESSION_EXIT=%d\nREGRESSION_CASES=%s\nREGRESSION_FAILS=%s\nREGRESSION_BASELINE_RED=%d\n' \
    "$build_rc" "${ascii_new:-missing}" "$ascii_rc" "$(( upstream_rc == 0 ? 1 : 0 ))" "${upstream_ok:-missing}" "$reg_rc" "$reg_cases" "$reg_fails" "$baseline_red" >> "$artifact"

  [ "$build_rc" = "0" ] || return 1
  [ "$ascii_rc" = "0" ] || return 1
  [ "$upstream_rc" = "0" ] || return 1
  [ "$reg_rc" = "0" ] || return 1
  [ "$ascii_new" = "0" ] || return 1
  [ "$reg_fails" = "0" ] || return 1
  [ "$reg_cases" -ge "$REGRESSION_MIN" ] || return 1
  [ "$baseline_red" = "1" ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" ASCII_NEW 0 || return 1
  token_is "$artifact" ASCII_SCAN_EXIT 0 || return 1
  token_is "$artifact" UPSTREAM_VERIFY_OK 1 || return 1
  token_is "$artifact" REGRESSION_EXIT 0 || return 1
  token_is "$artifact" REGRESSION_FAILS 0 || return 1
  token_is "$artifact" REGRESSION_BASELINE_RED 1 || return 1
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
