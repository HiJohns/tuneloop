#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3275.sh — evidence runner for #3275
#   维修师能力回收（商户成员移除 / 账号停用 / 档案停用）+ 网点级负例
#
# 用法：bash scripts/verify-3275.sh <r1..r7|all>
#   r1   docs/evidence/3275/R1-member-remove.txt
#        DELETE /api/admin/merchants/:id/members/:uid：先 IAM 逐码回收（只删
#        repair_technician）、后解绑；档案 inactive、users 镜像收敛、审计 1 行；
#        IAM 失败 → 500 且档案仍 active、解绑 0 次、成员行保留；
#        fn 已缺失（beaconiam 404 role not assigned）→ 幂等成功（#3275 R1 audit Bug 2）。
#   r2   docs/evidence/3275/R2-account-disable.txt
#        POST /api/admin/user-management/:id/mark-deleted：全部租户档案回收，
#        回收先于 DeleteUser；IAM 失败 → 500、DeleteUser 0 次、档案仍 active；
#        org 已无 fn → 停用仍成功（幂等）。
#   r3   docs/evidence/3275/R3-idempotent.txt
#        无 active 档案 → 零 IAM 回收、成员移除仍成功、审计不新增。
#   r4   docs/evidence/3275/R4-build.txt
#        `go build ./...` + `go test ./handlers -run TestTechCapability3275`；
#        用例数下限 5。
#   r5   docs/evidence/3275/R5-spec-docs.txt
#        permissions.md §4.2.1 回收节（fail-closed + D8 命名空间档案归属）+ api.md 两个端点的回收副作用。
#   r6   docs/evidence/3275/R6-ops-runbook.txt
#        ops runbook 四节齐备、两段只读巡检 SQL、零写语句、禁删硬规则。
#   r7   docs/evidence/3275/R7-site-negative.txt
#        DELETE /api/sites/:id/members/:uid：零回收、档案仍 active、成员行已删。
#   all  依次跑 r1..r7 两遍（第一遍落全部 artifact，第二遍做合同对账）。
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance 3275`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * token 由用例输出 `#3275 NAME=<int>`，runner 不手写取值。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量测试套件（P20）：只跑定向用例；`go build ./...` 由 r4 承担。
#
# 测试库由**环境**提供（POSTGRES_HOST / POSTGRES_PORT / POSTGRES_USER /
#   POSTGRES_PASSWORD / TUNELOOP_TEST_DB），脚本不写死主机名；数据库不可达时
#   `go test` 直接非 0（禁 skip），不静默判绿。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3275
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="e2511881af7b6473381dd7c42692ad2b29d09cc2"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3168/#3258/#3270 同口径的 15433 实例），绝不连开发库。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY="$WORK/body.txt"
: > "$BODY"

PROVENANCE="$WORK/provenance.txt"
if ! verify_lib_provenance "$ISSUE" > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout；值必须是整数）。
emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick NAME LOGFILE — 取用例最后一次输出的 `#3275 NAME=<int>`。
pick() {
  local name="$1" file="$2" value
  value="$(grep -oE "#3275 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--1}"
}

# emit_tokens LOGFILE NAME... — 每个 token 从用例观测值写入 artifact。
emit_tokens() {
  local log="$1" name value
  shift
  for name in "$@"; do
    value="$(pick "$name" "$log")"
    emit "$name" "$value" || MODE_FAIL=1
    [ "$value" = "-1" ] && MODE_FAIL=1
  done
  return 0
}

MODE_FAIL=0

# run_go_test <label> <package> <run-regex> <logfile>
run_go_test() {
  local label="$1" pkg="$2" selector="$3" log="$4"
  test_db_env
  (
    cd "$REPO/backend" || exit 2
    heavy go test "$pkg" -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -12
  return $rc
}

# finish_artifact <artifact-path>
finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  {
    cat "$PROVENANCE"
    cat "$BODY"
    printf '%s\n' "$result_line"
  } > "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:|^VERIFY_HIT|^VERIFY_MANUAL|^VERIFY_MISS=0|^VERIFY_MISMATCH=0' | tail -n 20
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") return 0 ;;
    *) return 1 ;;
  esac
}

# section_grep FILE START_RE END_RE PATTERN — 在 [START_RE, END_RE) 区间内统计 PATTERN 命中行数。
section_grep() {
  local file="$1" start="$2" end="$3" pattern="$4"
  [ -r "$file" ] || { printf '0\n'; return 0; }
  awk -v start="$start" -v end="$end" -v pat="$pattern" '
    $0 ~ start { insec = 1; next }
    insec && $0 ~ end { insec = 0 }
    insec && $0 ~ pat { n++ }
    END { print n + 0 }
  ' "$file"
}

run_mode() {
  MODE_FAIL=0
  : > "$BODY"
  case "$MODE" in
    r1)
      LOG="$WORK/r1.log"
      run_go_test "R1" ./handlers 'TestTechCapability3275MemberRemove' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" MEMBER_REMOVE_FN_REMOVE_CALLS MEMBER_REMOVE_CODE_OK \
        MEMBER_REMOVE_STAFF_PRESERVED MEMBER_REMOVE_PROFILE_INACTIVE MEMBER_REMOVE_AUDIT_ROWS \
        MEMBER_REMOVE_IAM_FAIL_HTTP MEMBER_REMOVE_IAM_FAIL_PROFILE_ACTIVE \
        MEMBER_REMOVE_IAM_FAIL_UNBIND_CALLS \
        MEMBER_REMOVE_FN_MISSING_HTTP MEMBER_REMOVE_FN_MISSING_PROFILE_INACTIVE
      finish_artifact "$OUT_DIR/R1-member-remove.txt"
      ;;

    r2)
      LOG="$WORK/r2.log"
      run_go_test "R2" ./handlers 'TestTechCapability3275AccountDisable' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" DISABLE_FN_REMOVE_CALLS DISABLE_REVOKE_BEFORE_DELETE \
        DISABLE_PROFILE_INACTIVE DISABLE_IAM_FAIL_HTTP DISABLE_IAM_FAIL_DELETE_USER_CALLS \
        DISABLE_IAM_FAIL_PROFILE_ACTIVE \
        DISABLE_FN_MISSING_HTTP DISABLE_FN_MISSING_PROFILE_INACTIVE
      finish_artifact "$OUT_DIR/R2-account-disable.txt"
      ;;

    r3)
      LOG="$WORK/r3.log"
      run_go_test "R3" ./handlers 'TestTechCapability3275Idempotent' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" IDEMPOTENT_FN_REMOVE_CALLS IDEMPOTENT_UNBIND_CALLS \
        IDEMPOTENT_AUDIT_ROWS IDEMPOTENT_HTTP
      finish_artifact "$OUT_DIR/R3-idempotent.txt"
      ;;

    r4)
      BUILD_LOG="$WORK/build.log"
      test_db_env
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$BUILD_LOG" 2>&1
      build_rc=$?
      [ "$build_rc" -ne 0 ] && { tail -n 20 "$BUILD_LOG" | sed 's/^/# build /' | tee -a "$BODY"; MODE_FAIL=1; }

      TEST_LOG="$WORK/r4-test.log"
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run 'TestTechCapability3275' -count=1 -v
      ) > "$TEST_LOG" 2>&1
      test_rc=$?
      strip_ansi "$TEST_LOG" > "$TEST_LOG.clean"
      grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)' "$TEST_LOG.clean" \
        | sed 's/^/# R4 /' | tee -a "$BODY" | tail -12
      [ "$test_rc" -ne 0 ] && MODE_FAIL=1

      cases="$(grep -cE '^--- PASS: TestTechCapability3275' "$TEST_LOG.clean" | tr -d ' ')"
      cases="${cases:-0}"

      emit BUILD_RC "$build_rc" || MODE_FAIL=1
      emit TEST_RC "$test_rc" || MODE_FAIL=1
      emit TEST_CASES "$cases" || MODE_FAIL=1

      [ "$build_rc" = "0" ] || MODE_FAIL=1
      [ "$test_rc" = "0" ] || MODE_FAIL=1
      [ "$cases" -ge 5 ] || MODE_FAIL=1
      finish_artifact "$OUT_DIR/R4-build.txt"
      ;;

    r5)
      PERM="docs/spec/permissions.md"
      API="docs/spec/api/api.md"

      revoke_section=0
      if [ -r "$PERM" ] && grep -q '^### 4.2.1 能力回收' "$PERM"; then
        revoke_section=1
      fi
      fail_closed=0
      ns_scope=0
      if [ "$revoke_section" = "1" ]; then
        fc="$(section_grep "$PERM" '^### 4\.2\.1 ' '^### ' 'fail-closed')"
        [ "${fc:-0}" -ge 1 ] && fail_closed=1
        # D8：命名空间管理员创建的档案不属于商户成员能力域（Rev 2 归属裁决）。
        nsc="$(section_grep "$PERM" '^### 4\.2\.1 ' '^### ' '命名空间管理员创建的档案.*不属于商户成员能力域')"
        [ "${nsc:-0}" -ge 1 ] && ns_scope=1
      fi
      member_revoke="$(section_grep "$API" '^##### 12\.3\.5\.4 ' '^##### |^---' 'repair_technician')"
      disable_revoke="$(section_grep "$API" '^### 8\.11\.4a ' '^### ' 'repair_technician')"

      info "permissions_revoke_section=$revoke_section fail_closed=$fail_closed ns_scope=$ns_scope member_revoke_lines=$member_revoke disable_revoke_lines=$disable_revoke"
      emit PERM_HAS_REVOKE_SECTION "$revoke_section" || MODE_FAIL=1
      emit PERM_HAS_FAIL_CLOSED "$fail_closed" || MODE_FAIL=1
      emit PERM_HAS_NS_SCOPE "$ns_scope" || MODE_FAIL=1
      emit API_HAS_MEMBER_REVOKE "$([ "${member_revoke:-0}" -ge 1 ] && echo 1 || echo 0)" || MODE_FAIL=1
      emit API_HAS_DISABLE_REVOKE "$([ "${disable_revoke:-0}" -ge 1 ] && echo 1 || echo 0)" || MODE_FAIL=1

      [ "$revoke_section" = "1" ] || MODE_FAIL=1
      [ "$fail_closed" = "1" ] || MODE_FAIL=1
      [ "$ns_scope" = "1" ] || MODE_FAIL=1
      [ "${member_revoke:-0}" -ge 1 ] || MODE_FAIL=1
      [ "${disable_revoke:-0}" -ge 1 ] || MODE_FAIL=1
      finish_artifact "$OUT_DIR/R5-spec-docs.txt"
      ;;

    r6)
      DOC="docs/ops/technician-capability.md"
      sections=0
      if [ -r "$DOC" ]; then
        sections="$(awk '
          /^## 1\. 适用范围/      { a = NR }
          /^## 2\. 三条回收路径/  { b = NR }
          /^## 3\. 只读巡检/      { c = NR }
          /^## 4\. 残留回收步骤/  { d = NR }
          END { print (a && b && c && d && a < b && b < c && c < d) ? 4 : 0 }
        ' "$DOC")"
      fi
      forbid_delete=0
      if [ -r "$DOC" ] && grep -qE '禁止.*technician_profiles.*行删除' "$DOC"; then
        forbid_delete=1
      fi
      readonly_sql=0
      write_statements=0
      if [ -r "$DOC" ]; then
        readonly_sql="$(awk '
          /^```sql/ { inblk = 1; has_select = 0; has_write = 0; next }
          /^```/ && inblk { if (has_select && !has_write) n++; inblk = 0; next }
          inblk && /SELECT/ { has_select = 1 }
          inblk && /(INSERT INTO|DELETE FROM|UPDATE [a-z_]+ SET)/ { has_write = 1 }
          END { print n + 0 }
        ' "$DOC")"
        write_statements="$(grep -cE '(INSERT INTO|DELETE FROM|UPDATE [a-z_]+ SET)' "$DOC" | tr -d ' ')"
      fi
      write_statements="${write_statements:-0}"

      info "ops_doc=$DOC sections=$sections forbid_delete=$forbid_delete readonly_sql=$readonly_sql write_statements=$write_statements"
      emit OPS_SECTIONS "$sections" || MODE_FAIL=1
      emit OPS_HAS_FORBID_DELETE "$forbid_delete" || MODE_FAIL=1
      emit OPS_HAS_READONLY_SQL "$readonly_sql" || MODE_FAIL=1
      emit OPS_WRITE_STATEMENTS "$write_statements" || MODE_FAIL=1

      [ "$sections" = "4" ] || MODE_FAIL=1
      [ "$forbid_delete" = "1" ] || MODE_FAIL=1
      [ "${readonly_sql:-0}" = "2" ] || MODE_FAIL=1
      [ "${write_statements:-1}" = "0" ] || MODE_FAIL=1
      finish_artifact "$OUT_DIR/R6-ops-runbook.txt"
      ;;

    r7)
      LOG="$WORK/r7.log"
      run_go_test "R7" ./handlers 'TestTechCapability3275SiteRemoveNegative' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" SITE_REMOVE_FN_REMOVE_CALLS SITE_REMOVE_PROFILE_ACTIVE SITE_REMOVE_MEMBER_ROWS
      finish_artifact "$OUT_DIR/R7-site-negative.txt"
      ;;
  esac
}

if [ "$MODE" = "all" ]; then
  overall=0
  for pass in 1 2; do
    for mode in r1 r2 r3 r4 r5 r6 r7; do
      printf '=== pass %s mode %s ===\n' "$pass" "$mode"
      MODE="$mode"
      run_mode || [ "$pass" = "1" ] || overall=1
    done
  done
  # 第二遍全绿才算通过（第一遍只负责把 artifact 落盘）。
  if [ "$overall" = "0" ]; then
    echo "ALL_MODES: PASS"
    exit 0
  fi
  echo "ALL_MODES: FAIL"
  exit 1
fi

run_mode
exit $?
