#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# #2911 — 一次性证据复活执行器：#2375 bundle 的 7 份 artifact 首行 provenance。
#
# 用法：
#   bash scripts/verify-2911.sh regen-all
#   bash scripts/verify-2911.sh regen-r1 .. regen-r7
#   bash scripts/verify-2911.sh r1 .. r7
#
# regen-* ：
#   regen-r1 .. regen-r3 / regen-r5 / regen-r6  后端定向用例重跑 + provenance 首行 + 零用例守卫
#   regen-r4                                   frontend-pc 构建日志
#   regen-r7                                   R7 人工回执只前置/替换 provenance 首行
#   regen-all                                  依次 regen-r1 .. regen-r7，任一失败即停
# r1 .. r7 ：
#   只读断言，stdout 首行为 provenance，其后为断言 token，末行 RESULT: PASS|FAIL。
#   产物由调用方重定向到 docs/evidence/2911/R*.txt（见 Accepted Plan §8）。
#
# 口径来源（Accepted Plan #2911）：
#   * provenance 首行 = `# build=<b> # commit=<c> # dirty=<d>`（字段间 ` # `），
#     与 ~/.config/opencode/scripts/evidence-artifacts.sh 的判定正则同形。
#   * dirty 只排除本次产物目录（docs/evidence/2375、docs/evidence/2911）与 tmp/。
#   * 零用例守卫：缺 `=== RUN` 或 `--- PASS: <期望用例>` → RESULT: FAIL + exit 1。
#   * 重命令（go test / npm run build）经 scripts/heavy-run.sh 持 host 锁。
#
# 退出码：0 = PASS，1 = FAIL，2 = 用法/基础设施错误。
set -uo pipefail

VALIDATOR="${OPENCODE_EVIDENCE_ARTIFACTS:-$HOME/.config/opencode/scripts/evidence-artifacts.sh}"
HEAVY_RUN="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "ERROR:not a git repository" >&2
  exit 2
}
cd "$REPO_ROOT" || exit 2

BUNDLE_ISSUE=2375
BUNDLE_DIR="docs/evidence/$BUNDLE_ISSUE"
BUNDLE="$BUNDLE_DIR/evidence.json"
SELF_DIR="docs/evidence/2911"
NEG_DIR="$SELF_DIR/neg"
R7_FILE="$BUNDLE_DIR/R7-role-column.md"
HEADER_RE='^# build=[^ ]+ # commit=[0-9a-f]{7,40} # dirty=(true|false)$'
R5_CASE="TestUpdateUserUnknownStatusKeepsRoleErrors_2375"
OLD_R5_CASE="TestUpdateUserPendingRoleErrors_2375"

usage() {
  sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'
}

# ---------------------------------------------------------------- provenance
compute_dirty() {
  local line path
  local dirty=false
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    path="${line:3}"
    case "$path" in
      *' -> '*) path="${path##* -> }" ;;
    esac
    case "$path" in
      tmp|tmp/|tmp/*|./tmp/*) continue ;;
      "$BUNDLE_DIR"|"$BUNDLE_DIR"/*) continue ;;
      "$SELF_DIR"|"$SELF_DIR"/*) continue ;;
    esac
    dirty=true
    break
  done <<< "$(git status --porcelain 2>/dev/null)"
  printf '%s' "$dirty"
}

BUILD="1.0.$(git rev-parse --short HEAD)"
COMMIT="$(git rev-parse HEAD)"
DIRTY="$(compute_dirty)"

header() { printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$DIRTY"; }

require_tools() {
  local missing=""
  command -v jq >/dev/null 2>&1 || missing="$missing jq"
  command -v git >/dev/null 2>&1 || missing="$missing git"
  [ -x "$VALIDATOR" ] || missing="$missing evidence-artifacts.sh"
  [ -x "$HEAVY_RUN" ] || missing="$missing heavy-run.sh"
  if [ -n "$missing" ]; then
    echo "ERROR:missing tool(s):$missing" >&2
    exit 2
  fi
}

bundle_artifacts() {
  jq -r '[.rows[]? | .artifacts[]? // empty] | .[]' "$BUNDLE" 2>/dev/null
}

bundle_field() { # field
  jq -r --arg f "$1" '.[$f] // empty' "$BUNDLE" 2>/dev/null
}

# ------------------------------------------------------------- regen: backend
run_go_test() { # test
  local test=$1
  (
    cd "$REPO_ROOT/backend" || exit 2
    export PATH="/usr/local/go/bin:${PATH}"
    export TMPDIR="${TMPDIR:-$REPO_ROOT/tmp/gobuild}"
    export GOCACHE="${GOCACHE:-$REPO_ROOT/tmp/gocache}"
    export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
    export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
    export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
    export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
    export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_verify2375}"
    export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
    export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
    mkdir -p "$TMPDIR" "$GOCACHE"
    bash "$HEAVY_RUN" -- go test ./handlers/ -run "^${test}$" -count=1 -v
  )
}

regen_backend() { # art test label
  local art=$1 test=$2 label=$3
  local tmp="$art.tmp.$$" rc=0 run_count=0 pass_count=0
  mkdir -p "$(dirname "$art")"
  header > "$tmp"
  run_go_test "$test" >> "$tmp" 2>&1 || rc=$?
  run_count="$(grep -c '^=== RUN' "$tmp" 2>/dev/null || true)"
  pass_count="$(grep -cE "^--- PASS: ${test}([[:space:]]|$)" "$tmp" 2>/dev/null || true)"
  if [ "$rc" -ne 0 ] || [ "${run_count:-0}" -lt 1 ] || [ "${pass_count:-0}" -ne 1 ]; then
    [ "${run_count:-0}" -lt 1 ] && printf 'TESTS_EXECUTED=0\n' >> "$tmp"
    printf '# RESULT: FAIL (rc=%s run=%s pass=%s)\n' "$rc" "${run_count:-0}" "${pass_count:-0}" >> "$tmp"
    mv "$tmp" "$art"
    printf 'RESULT: FAIL %s (rc=%s run=%s pass=%s) art=%s\n' \
      "$label" "$rc" "${run_count:-0}" "${pass_count:-0}" "$art" >&2
    return 1
  fi
  printf 'TESTS_EXECUTED=1\n# RESULT: PASS\n' >> "$tmp"
  mv "$tmp" "$art"
  printf 'RESULT: PASS %s (run=%s pass=%s) art=%s\n' "$label" "$run_count" "$pass_count" "$art"
}

# ------------------------------------------------------------ regen: frontend
regen_frontend() {
  local art="$BUNDLE_DIR/R4-list-role.txt" tmp="$BUNDLE_DIR/R4-list-role.txt.tmp.$$" rc=0
  mkdir -p "$(dirname "$art")"
  header > "$tmp"
  (
    cd "$REPO_ROOT/frontend-pc" || exit 2
    bash "$HEAVY_RUN" -- npm run build
  ) >> "$tmp" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ] || ! grep -q '✓ built in' "$tmp"; then
    printf '# RESULT: FAIL (rc=%s build_token_missing)\n' "$rc" >> "$tmp"
    mv "$tmp" "$art"
    printf 'RESULT: FAIL regen-r4 (rc=%s) art=%s\n' "$rc" "$art" >&2
    return 1
  fi
  printf 'BUILD_TOKEN=1\n# RESULT: PASS\n' >> "$tmp"
  mv "$tmp" "$art"
  printf 'RESULT: PASS regen-r4 art=%s\n' "$art"
}

# --------------------------------------------------------------- regen: R7
regen_receipt() {
  local tmp="$R7_FILE.tmp.$$"
  [ -f "$R7_FILE" ] || { echo "RESULT: FAIL regen-r7: missing $R7_FILE" >&2; return 1; }
  header > "$tmp"
  if head -n 1 "$R7_FILE" | grep -qE "$HEADER_RE"; then
    tail -n +2 "$R7_FILE" >> "$tmp"
  else
    cat "$R7_FILE" >> "$tmp"
  fi
  mv "$tmp" "$R7_FILE"
  if ! grep -q '^RESULT: PASS$' "$R7_FILE"; then
    echo "RESULT: FAIL regen-r7: receipt body lost its RESULT: PASS line ($R7_FILE)" >&2
    return 1
  fi
  printf 'RESULT: PASS regen-r7 art=%s\n' "$R7_FILE"
}

regen_all() {
  regen_backend "$BUNDLE_DIR/R1-role-errors.txt" "TestCreateUserRoleErrors_2375" regen-r1 || return 1
  regen_backend "$BUNDLE_DIR/R2-role-update.txt" "TestUpdateUserRole_2375" regen-r2 || return 1
  regen_backend "$BUNDLE_DIR/R3-forbidden.txt" "TestUpdateUserRoleForbidden_2375" regen-r3 || return 1
  regen_frontend || return 1
  regen_backend "$BUNDLE_DIR/R5-update-pending.txt" "$R5_CASE" regen-r5 || return 1
  regen_backend "$BUNDLE_DIR/R6-iam-mapping.txt" "TestUpdateUserRoleIAMPayload_2375" regen-r6 || return 1
  regen_receipt || return 1
}

# ---------------------------------------------------------------- assertions
fail_line() { printf '%s\n' "$1"; }

emit_header_ok() { # art -> 1/0
  local first
  first="$(head -n 1 "$1" 2>/dev/null || true)"
  if [[ "$first" =~ $HEADER_RE ]]; then printf '1'; else printf '0'; fi
}

emit_header_field() { # art field(2=build 3=commit 4=dirty)
  local first
  first="$(head -n 1 "$1" 2>/dev/null || true)"
  [[ "$first" =~ $HEADER_RE ]] || return 0
  case "$2" in
    2) printf '%s' "$(printf '%s\n' "$first" | sed -n 's/^# build=\([^ ]*\) # commit=[0-9a-f]\{7,40\} # dirty=\(true\|false\)$/\1/p')" ;;
    3) printf '%s' "$(printf '%s\n' "$first" | sed -n 's/^# build=[^ ]* # commit=\([0-9a-f]\{7,40\}\) # dirty=\(true\|false\)$/\1/p')" ;;
    4) printf '%s' "$(printf '%s\n' "$first" | sed -n 's/^# build=[^ ]* # commit=[0-9a-f]\{7,40\} # dirty=\(true\|false\)$/\1/p')" ;;
  esac
}

expect_true() { [ "$1" = "1" ]; }

r1() {
  local out rc problems artifacts token_ok=1
  out="$(bash "$VALIDATOR" --issue "$BUNDLE_ISSUE" --repo "$REPO_ROOT" 2>&1)"
  rc=$?
  problems="$(printf '%s\n' "$out" | grep -cE '^EA[0-9]+:' || true)"
  artifacts="$(bundle_artifacts | grep -c . || true)"
  printf 'BUNDLE_RC=%s\n' "$rc"
  if [ "$rc" -eq 0 ]; then printf 'BUNDLE_RESULT=PASS\n'; else printf 'BUNDLE_RESULT=FAIL\n'; fi
  printf 'ARTIFACTS=%s\n' "${artifacts:-0}"
  printf 'PROBLEMS=%s\n' "${problems:-0}"
  local valid=0 rel
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    [ "$(emit_header_ok "$rel")" = "1" ] && valid=$((valid + 1))
  done <<< "$(bundle_artifacts)"
  printf 'ARTIFACT_HEADERS_VALID=%s\n' "$valid"
  [ "$rc" -eq 0 ] || token_ok=0
  [ "${problems:-1}" -eq 0 ] || token_ok=0
  [ "${artifacts:-0}" -eq 7 ] || token_ok=0
  [ "$valid" -eq 7 ] || token_ok=0
  printf '%s\n' "$out" | sed 's/^/VALIDATOR: /'
  if [ "$token_ok" = "1" ]; then fail_line 'RESULT: PASS'; return 0; fi
  fail_line 'RESULT: FAIL'; return 1
}

r2() {
  local ev_build ev_commit ev_dirty token_ok=1
  local build_match=0 commit_match=0 dirty_false=0 sep_ok=0
  ev_build="$(bundle_field build)"
  ev_commit="$(bundle_field commit)"
  ev_dirty="$(jq -r 'if has("dirty") then (.dirty | tostring) else empty end' "$BUNDLE" 2>/dev/null)"
  local rel
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    [ -f "$rel" ] || continue
    [ "$(emit_header_field "$rel" 2)" = "$ev_build" ] && build_match=$((build_match + 1))
    local a_commit
    a_commit="$(emit_header_field "$rel" 3)"
    if [ -n "$a_commit" ] && { [ "$a_commit" = "$ev_commit" ] || [ "${ev_commit:0:${#a_commit}}" = "$a_commit" ]; }; then
      commit_match=$((commit_match + 1))
    fi
    [ "$(emit_header_field "$rel" 4)" = "false" ] && dirty_false=$((dirty_false + 1))
    if [ "$(head -n 1 "$rel" | grep -o ' # ' | wc -l)" -eq 2 ]; then
      sep_ok=$((sep_ok + 1))
    fi
  done <<< "$(bundle_artifacts)"
  local resolvable=0 ancestor=0
  git rev-parse --verify "${ev_commit}^{commit}" >/dev/null 2>&1 && resolvable=1
  if [ "$resolvable" = "1" ] && git merge-base --is-ancestor "$(git rev-parse "${ev_commit}^{commit}")" HEAD 2>/dev/null; then
    ancestor=1
  fi
  printf 'BUNDLE_BUILD=%s\n' "$ev_build"
  printf 'BUNDLE_COMMIT=%s\n' "$ev_commit"
  printf 'BUNDLE_DIRTY=%s\n' "$ev_dirty"
  printf 'HEADER_BUILD_MATCH=%s\n' "$build_match"
  printf 'HEADER_COMMIT_MATCH=%s\n' "$commit_match"
  printf 'HEADER_DIRTY_FALSE=%s\n' "$dirty_false"
  printf 'SEPARATOR_COUNT_OK=%s\n' "$sep_ok"
  printf 'COMMIT_RESOLVABLE=%s\n' "$resolvable"
  printf 'COMMIT_IS_ANCESTOR=%s\n' "$ancestor"
  [ "$build_match" -eq 7 ] || token_ok=0
  [ "$commit_match" -eq 7 ] || token_ok=0
  [ "$dirty_false" -eq 7 ] || token_ok=0
  [ "$sep_ok" -eq 7 ] || token_ok=0
  [ "$resolvable" -eq 1 ] || token_ok=0
  [ "$ancestor" -eq 1 ] || token_ok=0
  [ "$ev_dirty" = "false" ] || token_ok=0
  if [ "$token_ok" = "1" ]; then fail_line 'RESULT: PASS'; return 0; fi
  fail_line 'RESULT: FAIL'; return 1
}

r3() {
  local token_ok=1 old_hits=0 total_run=0
  local -a arts=(
    "$BUNDLE_DIR/R1-role-errors.txt:TestCreateUserRoleErrors_2375"
    "$BUNDLE_DIR/R2-role-update.txt:TestUpdateUserRole_2375"
    "$BUNDLE_DIR/R3-forbidden.txt:TestUpdateUserRoleForbidden_2375"
    "$BUNDLE_DIR/R5-update-pending.txt:$R5_CASE"
    "$BUNDLE_DIR/R6-iam-mapping.txt:TestUpdateUserRoleIAMPayload_2375"
  )
  local pair art test run_count pass_count label
  for pair in "${arts[@]}"; do
    art="${pair%%:*}"; test="${pair##*:}"
    run_count="$(grep -c '^=== RUN' "$art" 2>/dev/null || true)"
    pass_count="$(grep -cE "^--- PASS: ${test}([[:space:]]|$)" "$art" 2>/dev/null || true)"
    label="$(basename "$art" | cut -d- -f1)"
    printf '%s_RUN_COUNT=%s\n' "$label" "${run_count:-0}"
    printf '%s_PASS_COUNT=%s\n' "$label" "${pass_count:-0}"
    total_run=$((total_run + ${run_count:-0}))
    [ "${run_count:-0}" -ge 1 ] || token_ok=0
    [ "${pass_count:-0}" -eq 1 ] || token_ok=0
  done
  printf 'R5_PASS_LINE=%s\n' "$R5_CASE"
  grep -qE "^--- PASS: ${R5_CASE}([[:space:]]|$)" "$BUNDLE_DIR/R5-update-pending.txt" 2>/dev/null || token_ok=0
  old_hits="$(grep -rl "$OLD_R5_CASE" ./backend ./docs/evidence/2375 2>/dev/null | grep -v '^./docs/evidence/2911/' | grep -c . || true)"
  printf 'OLD_NAME_HITS=%s\n' "${old_hits:-0}"
  [ "${old_hits:-0}" -eq 0 ] || token_ok=0
  if [ "$total_run" -ge 1 ]; then printf 'TESTS_EXECUTED_GE1=1\n'; else printf 'TESTS_EXECUTED_GE1=0\n'; token_ok=0; fi
  if [ "$token_ok" = "1" ]; then fail_line 'RESULT: PASS'; return 0; fi
  fail_line 'RESULT: FAIL'; return 1
}

r4() {
  local art="$BUNDLE_DIR/R4-list-role.txt" token_ok=1 build_token=0 lines=0
  local header_valid
  header_valid="$(emit_header_ok "$art")"
  grep -q '✓ built in' "$art" 2>/dev/null && build_token=1
  lines="$(grep -c . "$art" 2>/dev/null || true)"
  printf 'BUILD_TOKEN=%s\n' "$build_token"
  printf 'HEADER_VALID=%s\n' "$header_valid"
  if [ "${lines:-0}" -ge 10 ]; then printf 'LOG_LINES_GE10=1\n'; else printf 'LOG_LINES_GE10=0\n'; token_ok=0; fi
  printf 'LOG_LINES=%s\n' "${lines:-0}"
  [ "$build_token" -eq 1 ] || token_ok=0
  [ "$header_valid" = "1" ] || token_ok=0
  if [ "$token_ok" = "1" ]; then fail_line 'RESULT: PASS'; return 0; fi
  fail_line 'RESULT: FAIL'; return 1
}

r5() {
  local token_ok=1 header_valid title_ok=0 executor_ok=0 final_ok=0 version=""
  header_valid="$(emit_header_ok "$R7_FILE")"
  [ "$(sed -n '2p' "$R7_FILE")" = "# R7-role-column 人工回执 — #2375" ] && title_ok=1
  grep -qx '> executor: user' "$R7_FILE" && executor_ok=1
  version="$(grep -o 'c8b44252b' "$R7_FILE" | head -n 1)"
  [ -n "$version" ] || version="none"
  [ "$(grep -v '^[[:space:]]*$' "$R7_FILE" | tail -n 1)" = "RESULT: PASS" ] && final_ok=1
  printf 'HEADER_VALID=%s\n' "$header_valid"
  printf 'TITLE_LINE_PRESERVED=%s\n' "$title_ok"
  printf 'EXECUTOR_USER=%s\n' "$executor_ok"
  printf 'RECEIPT_VERSION=%s\n' "$version"
  printf 'FINAL_LINE_PASS=%s\n' "$final_ok"
  [ "$header_valid" = "1" ] || token_ok=0
  [ "$title_ok" -eq 1 ] || token_ok=0
  [ "$executor_ok" -eq 1 ] || token_ok=0
  [ "$version" = "c8b44252b" ] || token_ok=0
  [ "$final_ok" -eq 1 ] || token_ok=0
  if [ "$token_ok" = "1" ]; then fail_line 'RESULT: PASS'; return 0; fi
  fail_line 'RESULT: FAIL'; return 1
}

r6() {
  local token_ok=1 rows=0 rows_pass=0 exists=0 prov_match=0 r5_ok=0 r7_exit=""
  rows="$(jq -r '.rows | length' "$BUNDLE" 2>/dev/null || echo 0)"
  rows_pass="$(jq -r '[.rows[] | select(.pass == true)] | length' "$BUNDLE" 2>/dev/null || echo 0)"
  jq -r '.rows[] | select(.id == "R5") | .assert' "$BUNDLE" 2>/dev/null | grep -q "$R5_CASE" && r5_ok=1
  r7_exit="$(jq -r '.rows[] | select(.id == "R7") | .exit' "$BUNDLE" 2>/dev/null || echo "")"
  local ev_build ev_commit rel
  ev_build="$(bundle_field build)"
  ev_commit="$(bundle_field commit)"
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    [ -f "$rel" ] && exists=$((exists + 1))
    if [ "$(emit_header_field "$rel" 2)" = "$ev_build" ] \
      && [ "$(emit_header_field "$rel" 3)" = "$ev_commit" ] \
      && [ "$(emit_header_field "$rel" 4)" = "false" ]; then
      prov_match=$((prov_match + 1))
    fi
  done <<< "$(bundle_artifacts)"
  printf 'ROWS=%s\n' "$rows"
  printf 'ROWS_PASS_TRUE=%s\n' "$rows_pass"
  printf 'R5_ASSERT_CURRENT_NAME=%s\n' "$r5_ok"
  printf 'R7_EXIT_ZERO=%s\n' "$([ "$r7_exit" = "0" ] && echo 1 || echo 0)"
  printf 'ARTIFACTS_EXIST=%s\n' "$exists"
  printf 'PROVENANCE_MATCH=%s\n' "$prov_match"
  [ "$rows" -eq 7 ] || token_ok=0
  [ "$rows_pass" -eq 7 ] || token_ok=0
  [ "$r5_ok" -eq 1 ] || token_ok=0
  [ "$r7_exit" = "0" ] || token_ok=0
  [ "$exists" -eq 7 ] || token_ok=0
  [ "$prov_match" -eq 7 ] || token_ok=0
  if [ "$token_ok" = "1" ]; then fail_line 'RESULT: PASS'; return 0; fi
  fail_line 'RESULT: FAIL'; return 1
}

r7() {
  local token_ok=1 before after neg1_rc=0 neg2_rc=0 out1 out2
  local neg1_hit=0 neg2_hit=0
  before="$(sha256sum "$BUNDLE" | awk '{print $1}')"
  out1="$(bash "$VALIDATOR" --evidence "$NEG_DIR/evidence-invalid.json" --repo "$REPO_ROOT" 2>&1)" || neg1_rc=$?
  out2="$(bash "$VALIDATOR" --evidence "$NEG_DIR/evidence-mismatch.json" --repo "$REPO_ROOT" 2>&1)" || neg2_rc=$?
  after="$(sha256sum "$BUNDLE" | awk '{print $1}')"
  printf '%s\n' "$out1" | grep -q 'invalid provenance header' && neg1_hit=1
  printf '%s\n' "$out2" | grep -q 'provenance mismatch' && neg2_hit=1
  printf 'NEG1_RC=%s\n' "$neg1_rc"
  printf 'NEG1_HIT=%s\n' "$([ "$neg1_hit" -eq 1 ] && echo 'invalid provenance header' || echo 'none')"
  printf 'NEG2_RC=%s\n' "$neg2_rc"
  printf 'NEG2_HIT=%s\n' "$([ "$neg2_hit" -eq 1 ] && echo 'provenance mismatch' || echo 'none')"
  printf 'REAL_BUNDLE_UNTOUCHED=%s\n' "$([ "$before" = "$after" ] && echo 1 || echo 0)"
  [ "$neg1_rc" -eq 1 ] || token_ok=0
  [ "$neg2_rc" -eq 1 ] || token_ok=0
  [ "$neg1_hit" -eq 1 ] || token_ok=0
  [ "$neg2_hit" -eq 1 ] || token_ok=0
  [ "$before" = "$after" ] || token_ok=0
  if [ "$token_ok" = "1" ]; then fail_line 'RESULT: PASS'; return 0; fi
  fail_line 'RESULT: FAIL'; return 1
}

assert_mode() { # rN
  local mode=$1 rc=0
  [ -f "$BUNDLE" ] || { echo "RESULT: FAIL: bundle not found ($BUNDLE)"; return 1; }
  header
  case "$mode" in
    r1) r1 || rc=$? ;;
    r2) r2 || rc=$? ;;
    r3) r3 || rc=$? ;;
    r4) r4 || rc=$? ;;
    r5) r5 || rc=$? ;;
    r6) r6 || rc=$? ;;
    r7) r7 || rc=$? ;;
    *) echo "RESULT: FAIL: unknown mode $mode"; return 2 ;;
  esac
  return "$rc"
}

# ---------------------------------------------------------------------- main
MODE="${1:-}"
[ -n "$MODE" ] || { usage >&2; exit 2; }
require_tools

case "$MODE" in
  regen-all) regen_all ;;
  regen-r1) regen_backend "$BUNDLE_DIR/R1-role-errors.txt" "TestCreateUserRoleErrors_2375" regen-r1 ;;
  regen-r2) regen_backend "$BUNDLE_DIR/R2-role-update.txt" "TestUpdateUserRole_2375" regen-r2 ;;
  regen-r3) regen_backend "$BUNDLE_DIR/R3-forbidden.txt" "TestUpdateUserRoleForbidden_2375" regen-r3 ;;
  regen-r4) regen_frontend ;;
  regen-r5) regen_backend "$BUNDLE_DIR/R5-update-pending.txt" "$R5_CASE" regen-r5 ;;
  regen-r6) regen_backend "$BUNDLE_DIR/R6-iam-mapping.txt" "TestUpdateUserRoleIAMPayload_2375" regen-r6 ;;
  regen-r7) regen_receipt ;;
  r1|r2|r3|r4|r5|r6|r7) assert_mode "$MODE" ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
