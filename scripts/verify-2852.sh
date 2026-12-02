#!/usr/bin/env bash
# verify-2852.sh — Evidence Contract executor for #2852.
#
# 缺陷：证据执行器把 `go test -run '<selector>' | tee $art` 的退出码当唯一判据，
# 选择器零匹配时 go test 仍 exit 0（打印 `ok <pkg> [no tests to run]`），产物没有
# `--- PASS:` 行却依然「绿色」。本执行器逐行产出红绿证据：
#
#   r1 → docs/evidence/2852/R1-guard-selftest.txt      守卫自检（零匹配必须 FAIL）
#   r2 → docs/evidence/2852/R2-2375-r5.txt             2375 R5 选择器对齐 + 重生成
#   r3 → docs/evidence/2852/R3-2461-r6.txt             2461 R6 转让语义对齐 + 重生成
#   r4 → docs/evidence/2852/R4-2461-r7.txt             2461 R7 转让失败对齐 + 重生成
#   r5 → docs/evidence/2852/R5-2454-precondition.txt   2454 前置阻断（不伪造绿）
#   r6 → docs/evidence/2852/R6-selector-inventory.txt  选择器清点（死选择器归零）
#   r7 → docs/evidence/2852/R7-build.txt               bash -n + 构建 + 绿色行回归
#
# 用法：bash scripts/verify-2852.sh <r1..r7> [<row> ...]
# 环境覆盖：POSTGRES_* / TUNELOOP_TEST_DB 由被调用的执行器负责；
#   BEACONIAM_DIR / BEACONIAM_TEST_REF 由 verify-2454.sh 解释。
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2852
EDIR="docs/evidence/$ISSUE"
TMP="$ROOT/tmp/evidence-$ISSUE"

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,19p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-7]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1..r7> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1..r7> [<row> ...]" >&2
  exit 2
fi

mkdir -p "$EDIR" "$TMP" || exit 2

# 本机 /tmp 是 3.8G tmpfs（配额紧）：编译 TMPDIR 与 Go 构建缓存必须放 HOME 大磁盘，
# 否则 `go test` 编译期直接 quota exceeded（同 verify-2816.sh / verify-2454.sh 的处置）。
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-$ISSUE}"
export GOTMPDIR="${GOTMPDIR:-$TMPDIR}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$TMPDIR" "$GOCACHE" || exit 2

GUARD="scripts/go-test-guard.sh"
HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

COMMIT="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

# 重命令（go build / go test）统一经 host 锁（#2651）。
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-2700}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  # 证据目录与 tmp/ 由本执行器自身重写，必须排除，否则 dirty=false 永远不成立。
  d="$(git status --porcelain --untracked-files=no -- . ':(exclude)docs/evidence' ':(exclude)tmp' 2>/dev/null)"
  if [ -z "$d" ]; then printf 'false'; else printf 'true'; fi
}

provenance() { printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)"; }

LAST_ARTIFACT=""
header() {
  LAST_ARTIFACT="$1"
  provenance > "$1"
}

token_is() { grep -Eq "^$2=$3$" "$1"; }

count_lines() { # <file> <fixed-string>
  local n
  n="$(grep -cF -- "$2" "$1" 2>/dev/null || true)"
  case "${n:-}" in
    ''|*[!0-9]*) n=0 ;;
  esac
  printf '%s' "$n"
}

# 把 `file.go:123: TOKEN=V TOKEN2=V2` 形态拆成一行一个 TOKEN=V，便于逐 token 断言。
extract_tokens() { # <file>
  sed -nE 's/^.*\.go:[0-9]+: //p' "$1" \
    | tr ' ' '\n' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

# guards_executed <log> : 打印 TESTS_EXECUTED=<n>，零用例返回 1。
guards_executed() { # <log> <label>
  GTG_TMP_ROOT="$ROOT/tmp" bash "$GUARD" --log "$1" "$2"
}

# selector_2375 <mode> : 从 verify-2375.sh 的 case 表取该行的选择器名。
selector_2375() {
  sed -nE "s/.*${1}\).*TEST='\\^([A-Za-z0-9_]+)\\$'.*/\\1/p" scripts/verify-2375.sh | head -1
}

# selector_2461 <row> : 从 verify-2461.sh 的该行块取第一个选择器名。
selector_2461() {
  sed -nE "/^  ${1}\)/,/;;/p" scripts/verify-2461.sh | grep -oE 'Test[A-Za-z0-9_]+' | head -1
}

# ---------------------------------------------------------------------------
# R1 守卫红绿自检
# ---------------------------------------------------------------------------
row_r1() {
  local artifact="$EDIR/R1-guard-selftest.txt" log="$TMP/r1-guard-selftest.log" rc
  header "$artifact"
  GTG_TMP_ROOT="$ROOT/tmp" bash "$GUARD" --self-test > "$log" 2>&1
  rc=$?
  cat "$log" >> "$artifact"
  printf 'SELFTEST_EXIT=%d\n' "$rc" >> "$artifact"

  [ "$rc" -eq 0 ] || return 1
  token_is "$artifact" ZERO_TESTS_FAIL 1 || return 1
  token_is "$artifact" ZERO_TESTS_EXIT 1 || return 1
  token_is "$artifact" REAL_TESTS_PASS 1 || return 1
  token_is "$artifact" SELFTEST PASS || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R2 2375 R5：选择器对齐 + 重生成历史产物
# ---------------------------------------------------------------------------
row_r2() {
  local artifact="$EDIR/R2-2375-r5.txt" log="$TMP/r2-2375-r5.log"
  local src="docs/evidence/2375/R5-update-pending.txt"
  local old_name="TestUpdateUserPendingRoleErrors_2375"
  local sel rc real_pass old_absent=1 ran n_exec

  header "$artifact"
  bash scripts/verify-2375.sh r5-pending > "$log" 2>&1
  rc=$?

  sel="$(selector_2375 'r5-pending')"
  [ -f "$src" ] && cat "$src" >> "$artifact"

  real_pass="$(count_lines "$src" "--- PASS: ${sel:-__none__}")"
  if [ "$(count_lines "$src" "$old_name")" -ne 0 ] \
     || [ "$(count_lines scripts/verify-2375.sh "$old_name")" -ne 0 ]; then
    old_absent=0
  fi
  if ran="$(guards_executed "$src" "2852-r2-2375-r5" 2>&1)"; then :; else ran="$(printf '%s' "$ran" | head -1)"; fi
  n_exec="$(printf '%s' "$ran" | sed -n 's/^TESTS_EXECUTED=//p' | head -1)"

  {
    printf 'SOURCE_ARTIFACT=%s\n' "$src"
    printf 'SELECTOR=%s\n' "${sel:-none}"
    printf 'REAL_PASS_LINE=%s\n' "$real_pass"
    printf 'OLD_TEST_NAME_ABSENT=%s\n' "$old_absent"
    printf 'GO_TEST_EXIT=%s\n' "$rc"
    printf 'TESTS_EXECUTED=%s\n' "${n_exec:-0}"
  } >> "$artifact"

  [ "$rc" -eq 0 ] || return 1
  [ "${real_pass:-0}" -ge 1 ] || return 1
  token_is "$artifact" OLD_TEST_NAME_ABSENT 1 || return 1
  token_is "$artifact" SELECTOR "${sel:-none}" || return 1
  [ "${n_exec:-0}" -ge 1 ] || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R3/R4 2461 R6/R7：以 #2546 转让语义为权威口径重生成
# ---------------------------------------------------------------------------
row_r3() {
  local artifact="$EDIR/R3-2461-r6.txt" log="$TMP/r3-2461-r6.log"
  local src="docs/evidence/2461/R6-merchant-compensate.txt"
  local sel rc real_pass n_exec new_owner=1 half_state=1

  header "$artifact"
  bash scripts/verify-2461.sh r6 > "$log" 2>&1
  rc=$?

  sel="$(selector_2461 r6)"
  [ -f "$src" ] && cat "$src" >> "$artifact"

  real_pass="$(count_lines "$src" "--- PASS: ${sel:-__none__}")"
  # 旧口径（bind+demote 补偿）必须不再出现；出现即说明仍在跑旧语义。
  [ "$(count_lines "$src" 'MSG_CONTAINS=旧管理员降级失败')" -eq 0 ] || new_owner=0
  [ "$(count_lines "$src" 'ADMIN_PENDING=true')" -eq 0 ] || half_state=0
  if ran_out="$(guards_executed "$src" "2852-r3-2461-r6" 2>&1)"; then :; else ran_out="$(printf '%s' "$ran_out" | head -1)"; fi
  n_exec="$(printf '%s' "$ran_out" | sed -n 's/^TESTS_EXECUTED=//p' | head -1)"

  {
    printf 'SOURCE_ARTIFACT=%s\n' "$src"
    printf 'SELECTOR=%s\n' "${sel:-none}"
    printf 'REAL_PASS_LINE=%s\n' "$real_pass"
    printf 'NEW_OWNER_SEMANTICS=%s\n' "$new_owner"
    printf 'NO_HALF_STATE=%s\n' "$half_state"
    printf 'GO_TEST_EXIT=%s\n' "$rc"
    printf 'TESTS_EXECUTED=%s\n' "${n_exec:-0}"
  } >> "$artifact"

  [ "$rc" -eq 0 ] || return 1
  [ "${real_pass:-0}" -ge 1 ] || return 1
  token_is "$artifact" NEW_OWNER_SEMANTICS 1 || return 1
  token_is "$artifact" NO_HALF_STATE 1 || return 1
  [ "${n_exec:-0}" -ge 1 ] || return 1
  return 0
}

row_r4() {
  local artifact="$EDIR/R4-2461-r7.txt" log="$TMP/r4-2461-r7.log"
  local src="docs/evidence/2461/R7-merchant-bind-pending.txt"
  local sel rc real_pass n_exec no_half=1 old_status=1

  header "$artifact"
  bash scripts/verify-2461.sh r7 > "$log" 2>&1
  rc=$?

  sel="$(selector_2461 r7)"
  [ -f "$src" ] && cat "$src" >> "$artifact"

  real_pass="$(count_lines "$src" "--- PASS: ${sel:-__none__}")"
  [ "$(count_lines "$src" 'ADMIN_PENDING=true')" -eq 0 ] || no_half=0
  [ "$(count_lines "$src" 'STATUS=200')" -eq 0 ] || old_status=0
  if ran_out="$(guards_executed "$src" "2852-r4-2461-r7" 2>&1)"; then :; else ran_out="$(printf '%s' "$ran_out" | head -1)"; fi
  n_exec="$(printf '%s' "$ran_out" | sed -n 's/^TESTS_EXECUTED=//p' | head -1)"

  {
    printf 'SOURCE_ARTIFACT=%s\n' "$src"
    printf 'SELECTOR=%s\n' "${sel:-none}"
    printf 'REAL_PASS_LINE=%s\n' "$real_pass"
    printf 'NO_HALF_STATE=%s\n' "$no_half"
    printf 'OLD_SUCCESS_STATUS_ABSENT=%s\n' "$old_status"
    printf 'GO_TEST_EXIT=%s\n' "$rc"
    printf 'TESTS_EXECUTED=%s\n' "${n_exec:-0}"
  } >> "$artifact"

  [ "$rc" -eq 0 ] || return 1
  [ "${real_pass:-0}" -ge 1 ] || return 1
  token_is "$artifact" NO_HALF_STATE 1 || return 1
  token_is "$artifact" OLD_SUCCESS_STATUS_ABSENT 1 || return 1
  [ "${n_exec:-0}" -ge 1 ] || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R5 2454 前置阻断：上游缺用例时显式 INFRA-BLOCKED，不伪造绿、不改历史产物
# ---------------------------------------------------------------------------
row_r5() {
  local artifact="$EDIR/R5-2454-precondition.txt" log="$TMP/r5-2454-precondition.log"
  local src="docs/evidence/2454/R1-iam-code-org.txt"
  local before="" after="" rc outcome hint fake_green=0 untouched=0 no_tests=0

  header "$artifact"
  [ -f "$src" ] && before="$(sha256sum "$src" | awk '{print $1}')"

  bash scripts/verify-2454.sh r1 > "$log" 2>&1
  rc=$?

  [ -f "$src" ] && after="$(sha256sum "$src" | awk '{print $1}')"
  cat "$log" >> "$artifact"

  if [ "$rc" = "3" ] && grep -q 'INFRA-BLOCKED' "$log"; then
    outcome="INFRA-BLOCKED"
  else
    outcome="NOT-BLOCKED-exit-$rc"
  fi
  hint="$(sed -n 's/^BEACONIAM_REF_HINT=//p' "$log" | head -1)"

  # 「假绿」= 零用例（[no tests to run]）却以 0 退出。
  if grep -qF '[no tests to run]' "$log"; then
    no_tests=1
    [ "$rc" = "0" ] && fake_green=1
  fi
  if [ -n "$before" ] && [ "$before" = "$after" ]; then
    untouched=1
  fi

  {
    printf 'SOURCE_ARTIFACT=%s\n' "$src"
    printf 'OUTCOME=%s\n' "$outcome"
    printf 'BEACONIAM_REF_HINT=%s\n' "${hint:-none}"
    printf 'FAKE_GREEN=%s\n' "$fake_green"
    printf 'ZERO_TEST_MARKER_SEEN=%s\n' "$no_tests"
    printf 'HISTORICAL_ARTIFACT_UNTOUCHED=%s\n' "$untouched"
    printf 'VERIFY_EXIT=%s\n' "$rc"
  } >> "$artifact"

  token_is "$artifact" OUTCOME INFRA-BLOCKED || return 1
  token_is "$artifact" FAKE_GREEN 0 || return 1
  token_is "$artifact" BEACONIAM_REF_HINT origin/fix/500-code-org || return 1
  token_is "$artifact" HISTORICAL_ARTIFACT_UNTOUCHED 1 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R6 选择器清点
# ---------------------------------------------------------------------------
row_r6() {
  local artifact="$EDIR/R6-selector-inventory.txt"
  local inv="$TMP/backend-test-inventory.txt"
  local gate_present=0 stale=0 row name mode hits in_scripts
  local new_count=0 new_resolved=0 edited_resolved=0
  local -a dead_rows=(
    "TestUpdateUserPendingRoleErrors_2375|replaced"
    "TestUpdateMerchantAdminDemoteFailureCompensates_2461|replaced"
    "TestUpdateMerchantAdminBindFailureVisible_2461|replaced"
    "TestAuthorizationCodeGrant_BoundOrgContext_500|gated"
    "TestAuthorizationCodeGrant_LegacyCodeMultiOrg_OrgNotSelected_500|gated"
    "TestSelectOrg_(BindsCodeAndIsExchangeable|RejectsForeignCode)_500|gated"
  )
  local -a edited=(
    "TestUpdateUserUnknownStatusKeepsRoleErrors_2375"
    "TestUpdateMerchantAdminTransferReplacesBindDemote_2461"
    "TestUpdateMerchantAdminTransferFailureVisible_2461"
  )

  header "$artifact"

  grep -rhoE '^func (Test|Example|Benchmark)[A-Za-z0-9_]+' backend --include='*_test.go' 2>/dev/null \
    | sed -E 's/^func //' | sort -u > "$inv"

  grep -q 'require_beaconiam_500_tests' scripts/verify-2454.sh && gate_present=1

  {
    echo '# authority: HITS = occurrences of the dead selector in backend/**/*_test.go'
    echo '#            (the authoritative test inventory of this repository)'
    echo '# gated = kept verbatim per Decision Lock D3 but behind the beaconiam upstream anchor'
  } >> "$artifact"

  for row in "${dead_rows[@]}"; do
    name="${row%|*}"
    mode="${row##*|}"
    hits="$(grep -cE "$name" "$inv" 2>/dev/null || true)"
    case "${hits:-}" in ''|*[!0-9]*) hits=0 ;; esac
    in_scripts="$(grep -rcE "$name" scripts/verify-2375.sh scripts/verify-2454.sh scripts/verify-2461.sh 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')"
    printf 'DEAD_SELECTOR[%s] HITS=%s MODE=%s IN_SCRIPTS=%s\n' "$name" "$hits" "$mode" "$in_scripts" >> "$artifact"
    if [ "$mode" = "replaced" ] && [ "${in_scripts:-0}" -ne 0 ]; then
      stale=$((stale + 1))
    fi
    if [ "$mode" = "gated" ] && [ "$gate_present" -ne 1 ]; then
      stale=$((stale + 1))
    fi
  done

  # 新选择器：本单修复的执行器（verify-2375.sh）在修后的选择器表，
  # 每个首段必须能在 backend/**/*_test.go 找到对应 func。
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    new_count=$((new_count + 1))
    if grep -qxF "$name" "$inv"; then
      printf 'NEW_SELECTOR[%s] RESOLVED=1\n' "$name" >> "$artifact"
      new_resolved=$((new_resolved + 1))
    else
      printf 'NEW_SELECTOR[%s] RESOLVED=0\n' "$name" >> "$artifact"
    fi
  done < <(sed -nE "s/.*TEST='\\^([A-Za-z0-9_]+)\\$'.*/\\1/p" scripts/verify-2375.sh)

  # 被本单改写的 3 个选择器（2375 R5 / 2461 R6 / 2461 R7）逐个反查，避免「只清点不落地」。
  for name in "${edited[@]}"; do
    if grep -qxF "$name" "$inv"; then
      printf 'EDITED_SELECTOR[%s] RESOLVED=1\n' "$name" >> "$artifact"
      edited_resolved=$((edited_resolved + 1))
    else
      printf 'EDITED_SELECTOR[%s] RESOLVED=0\n' "$name" >> "$artifact"
    fi
  done

  printf 'STALE_SELECTORS=%s\n' "$stale" >> "$artifact"
  printf 'NEW_SELECTORS=%s\n' "$new_count" >> "$artifact"
  printf 'NEW_SELECTORS_RESOLVED=%s\n' "$new_resolved" >> "$artifact"
  printf 'EDITED_SELECTORS_RESOLVED=%s\n' "$edited_resolved" >> "$artifact"
  printf 'BEACONIAM_500_ANCHOR_PRESENT=%s\n' "$gate_present" >> "$artifact"

  local ok=1
  [ "$stale" -eq 0 ] || ok=0
  [ "$new_count" -eq 5 ] && [ "$new_resolved" -eq 5 ] || ok=0
  [ "$edited_resolved" -eq 3 ] || ok=0
  printf 'INVENTORY_OK=%s\n' "$ok" >> "$artifact"

  [ "$ok" -eq 1 ] || return 1
  token_is "$artifact" STALE_SELECTORS 0 || return 1
  token_is "$artifact" NEW_SELECTORS 5 || return 1
  token_is "$artifact" NEW_SELECTORS_RESOLVED 5 || return 1
  token_is "$artifact" INVENTORY_OK 1 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R7 语法 / 构建 / 绿色行回归
# ---------------------------------------------------------------------------
row_r7() {
  local artifact="$EDIR/R7-build.txt" log_b="$TMP/r7-build.log" log_r="$TMP/r7-regression.log"
  local reg_dir="$TMP/2461-regression"
  local regart="$reg_dir/R5-template-errors.txt"
  local reg_sel="TestUpdateMemberRoleTemplateErrorsVisible_2461"
  local bn=0 build_rc=0 reg_rc=0 reg_pass=0 n_exec=0 f ran_out

  header "$artifact"

  for f in scripts/go-test-guard.sh scripts/verify-2852.sh scripts/verify-2375.sh scripts/verify-2461.sh scripts/verify-2454.sh; do
    if ! bash -n "$f" > "$TMP/bash-n.log" 2>&1; then
      bn=1
      printf 'BASH_N_FAIL=%s\n' "$f" >> "$artifact"
      cat "$TMP/bash-n.log" >> "$artifact"
    fi
  done
  printf 'BASH_N_EXIT=%s\n' "$bn" >> "$artifact"

  ( cd backend && run_heavy go build ./... ) > "$log_b" 2>&1
  build_rc=$?
  { echo '--- go build ./...'; tail -20 "$log_b"; } >> "$artifact"
  printf 'BUILD_EXIT=%s\n' "$build_rc" >> "$artifact"

  # 绿色行回归：守卫不得误伤原本就绿的执行器行（产物写临时目录，不改其它 Issue 的已提交产物）。
  rm -rf "$reg_dir"
  VERIFY_2461_EVID_DIR="$reg_dir" bash scripts/verify-2461.sh r5 > "$log_r" 2>&1
  reg_rc=$?
  { echo '--- verify-2461.sh r5 (regression)'; tail -20 "$log_r"; } >> "$artifact"
  printf 'R5_REGRESSION_EXIT=%s\n' "$reg_rc" >> "$artifact"

  if [ "$(count_lines "$regart" "--- PASS: $reg_sel")" -ge 1 ]; then
    reg_pass=1
  fi
  printf 'R5_REGRESSION_PASS=%s\n' "$reg_pass" >> "$artifact"

  if ran_out="$(guards_executed "$regart" "2852-r7-regression" 2>&1)"; then :; else ran_out="$(printf '%s' "$ran_out" | head -1)"; fi
  n_exec="$(printf '%s' "$ran_out" | sed -n 's/^TESTS_EXECUTED=//p' | head -1)"
  printf 'TESTS_EXECUTED=%s\n' "${n_exec:-0}" >> "$artifact"

  [ "$bn" -eq 0 ] || return 1
  [ "$build_rc" -eq 0 ] || return 1
  [ "$reg_rc" -eq 0 ] || return 1
  token_is "$artifact" BASH_N_EXIT 0 || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" R5_REGRESSION_PASS 1 || return 1
  [ "${n_exec:-0}" -ge 1 ] || return 1
  return 0
}

RC=0
for row in "${ROWS[@]}"; do
  LAST_ARTIFACT=""
  if "row_$row"; then
    if [ -n "$LAST_ARTIFACT" ]; then
      printf 'RESULT: PASS\nROW=%s\n' "$row" >> "$LAST_ARTIFACT"
    fi
    echo "RESULT: PASS ($row)"
  else
    if [ -n "$LAST_ARTIFACT" ]; then
      printf 'RESULT: FAIL\nROW=%s\n' "$row" >> "$LAST_ARTIFACT"
    fi
    echo "RESULT: FAIL ($row)" >&2
    RC=1
  fi
done
exit "$RC"
