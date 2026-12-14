#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3343.sh — evidence runner for #3343
#   维修师能力回收的**第二类 404**（IAM 关系已解绑/已停用）必须幂等
#
# 用法：bash scripts/verify-3343.sh <r1..r6|all>
#   r1   docs/evidence/3343/R1-member-remove-relation-missing.txt
#        DELETE /api/admin/merchants/:id/members/:uid：逐码回收返回 404
#        `user not found in organization`（该 org 无 active 关系）→ 200、档案 inactive、
#        成员行删除、审计 1 行；其它 404（`{"error":"not found"}`）→ 500 且零本地变更。
#   r2   docs/evidence/3343/R2-account-disable-relation-missing.txt
#        POST /api/admin/user-management/:id/mark-deleted：关系缺失 404 → 200、档案
#        inactive、账号 inactive、DeleteUser 1 次；其它 404 → 500、账号仍 active、
#        DeleteUser 0 次。
#   r3   docs/evidence/3343/R3-client-predicate.txt
#        services.RemoveFunctionalRole 谓词：两类 404 → nil；其它 404 / 403 → error。
#   r4   docs/evidence/3343/R4-spec-docs.txt
#        permissions.md §4.2.1 + api.md §1.5.5 / §8.11.4a / §12.3.5.4 均登记第二类 404。
#   r5   docs/evidence/3343/R5-ops-docs.txt
#        ops runbook 镜像口径（只 `users.role` 派生 + DeriveRoles 单一 owner）、失败分类
#        含第二类 404、identity 幂等句、代码注释收敛、runbook 零写语句。
#   r6   docs/evidence/3343/R6-build.txt
#        `go build ./...` + handlers / services 两包定向用例；`--- PASS` 行数下限 7。
#   all  依次跑 r1..r6 两遍（第一遍落全部 artifact，第二遍做合同对账）。
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance 3343`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * token 由用例输出 `#3343 NAME=<int>`，runner 不手写取值。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量测试套件（P20）：只跑定向用例；`go build ./...` 由 r6 承担。
#
# 测试库由**环境**提供（POSTGRES_HOST / POSTGRES_PORT / POSTGRES_USER /
#   POSTGRES_PASSWORD / TUNELOOP_TEST_DB），脚本不写死主机名；数据库不可达时
#   `go test` 直接非 0（禁 skip），不静默判绿。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3343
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
FIX_COMMIT_PIN="5fb115e8102b449006412157c269479ec5a89062"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3168/#3258/#3275 同口径的 15433 实例），绝不连开发库。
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

# pick NAME LOGFILE — 取用例最后一次输出的 `#3343 NAME=<int>`。
pick() {
  local name="$1" file="$2" value
  value="$(grep -oE "#3343 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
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
      run_go_test "R1" ./handlers 'TestTechCapability3343MemberRemoveRelationMissing' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" MEMBER_REMOVE_REL404_HTTP MEMBER_REMOVE_REL404_PROFILE_INACTIVE \
        MEMBER_REMOVE_REL404_MEMBER_ROWS MEMBER_REMOVE_REL404_AUDIT_ROWS \
        MEMBER_REMOVE_UNKNOWN404_HTTP MEMBER_REMOVE_UNKNOWN404_PROFILE_ACTIVE \
        MEMBER_REMOVE_UNKNOWN404_MEMBER_ROWS
      finish_artifact "$OUT_DIR/R1-member-remove-relation-missing.txt"
      ;;

    r2)
      LOG="$WORK/r2.log"
      run_go_test "R2" ./handlers 'TestTechCapability3343AccountDisableRelationMissing' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" DISABLE_REL404_HTTP DISABLE_REL404_PROFILE_INACTIVE \
        DISABLE_REL404_USER_INACTIVE DISABLE_REL404_DELETE_USER_CALLS \
        DISABLE_UNKNOWN404_HTTP DISABLE_UNKNOWN404_USER_ACTIVE \
        DISABLE_UNKNOWN404_DELETE_USER_CALLS
      finish_artifact "$OUT_DIR/R2-account-disable-relation-missing.txt"
      ;;

    r3)
      LOG="$WORK/r3.log"
      run_go_test "R3" ./services 'TestFunctionalRoleRemoveIdempotent3343' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" SVC_RELATION_MISSING_OK SVC_ROLE_NOT_ASSIGNED_OK \
        SVC_UNKNOWN_404_ERR SVC_FORBIDDEN_ERR
      finish_artifact "$OUT_DIR/R3-client-predicate.txt"
      ;;

    r4)
      PERM="docs/spec/permissions.md"
      API="docs/spec/api/api.md"

      # permissions.md §4.2.1：幂等句必须登记第二类 404（关系不存在/已停用）。
      perm_rel404="$(section_grep "$PERM" '^### 4[.]2[.]1 ' '^### ' 'user not found in organization')"
      # api.md §1.5.5 回收副作用摘要。
      api_summary_rel404="$(section_grep "$API" '^#### 1[.]5[.]5 ' '^(####|###|##) ' 'user not found in organization')"
      # api.md §8.11.4a 标记删除用户（停用入口）。
      api_disable_rel404="$(section_grep "$API" '^### 8[.]11[.]4a ' '^### ' 'user not found in organization')"
      # api.md §12.3.5.4 移除商户成员。
      api_member_rel404="$(section_grep "$API" '^##### 12[.]3[.]5[.]4 ' '^##### |^#### |^### ' 'user not found in organization')"

      info "perm_spec_rel404_lines=$perm_rel404 api_summary_rel404_lines=$api_summary_rel404 api_disable_rel404_lines=$api_disable_rel404 api_member_rel404_lines=$api_member_rel404"
      emit PERM_SPEC_REL404 "$([ "${perm_rel404:-0}" -ge 1 ] && echo 1 || echo 0)" || MODE_FAIL=1
      emit API_SUMMARY_REL404 "$([ "${api_summary_rel404:-0}" -ge 1 ] && echo 1 || echo 0)" || MODE_FAIL=1
      emit API_DISABLE_REL404 "$([ "${api_disable_rel404:-0}" -ge 1 ] && echo 1 || echo 0)" || MODE_FAIL=1
      emit API_MEMBER_REL404 "$([ "${api_member_rel404:-0}" -ge 1 ] && echo 1 || echo 0)" || MODE_FAIL=1

      [ "${perm_rel404:-0}" -ge 1 ] || MODE_FAIL=1
      [ "${api_summary_rel404:-0}" -ge 1 ] || MODE_FAIL=1
      [ "${api_disable_rel404:-0}" -ge 1 ] || MODE_FAIL=1
      [ "${api_member_rel404:-0}" -ge 1 ] || MODE_FAIL=1
      finish_artifact "$OUT_DIR/R4-spec-docs.txt"
      ;;

    r5)
      DOC="docs/ops/technician-capability.md"
      IDENT="docs/ops/technician-identity.md"
      PROFILE="backend/handlers/technician_profile.go"

      # 镜像口径：§1 顺序固定行不得再写双列镜像，必须点名 DeriveRoles 单一 owner。
      mirror_stale="$(section_grep "$DOC" '^## 1[.] 适用范围' '^## 2[.] ' 'users[.]role/roles')"
      mirror_owner="$(section_grep "$DOC" '^## 1[.] 适用范围' '^## 2[.] ' 'services[.]DeriveRoles')"
      mirror_scope=0
      if [ "${mirror_stale:-0}" = "0" ] && [ "${mirror_owner:-0}" -ge 1 ]; then
        mirror_scope=1
      fi
      # §4 失败分类必须覆盖「关系不存在/已停用」的第二类 404。
      ops_rel404="$(section_grep "$DOC" '^## 4[.] 残留回收步骤' '^## |^---' 'user not found in organization')"
      # identity 幂等句必须含第二类 404。
      ident_rel404="$(section_grep "$IDENT" '^## 写路径' '^## 判定入口' 'user not found in organization')"
      # 代码注释收敛：只写 `users.role` 派生、`users.roles` 归 DeriveRoles。
      code_comment=0
      if [ -r "$PROFILE" ] \
        && grep -q 'DeriveRoles' "$PROFILE" \
        && ! grep -q 'users[.]role/roles' "$PROFILE"; then
        code_comment=1
      fi
      # runbook 必须零写语句（只读巡检）。
      write_statements="$(grep -cE '(INSERT INTO|DELETE FROM|UPDATE [a-z_]+ SET)' "$DOC" 2>/dev/null | tr -d ' ')"
      write_statements="${write_statements:-0}"

      info "mirror_stale_lines=$mirror_stale mirror_owner_lines=$mirror_owner ops_rel404_lines=$ops_rel404 ident_rel404_lines=$ident_rel404 code_comment=$code_comment write_statements=$write_statements"
      emit OPS_MIRROR_SCOPE_OK "$mirror_scope" || MODE_FAIL=1
      emit OPS_REL404_CLAUSE "$([ "${ops_rel404:-0}" -ge 1 ] && echo 1 || echo 0)" || MODE_FAIL=1
      emit IDENT_REL404_CLAUSE "$([ "${ident_rel404:-0}" -ge 1 ] && echo 1 || echo 0)" || MODE_FAIL=1
      emit CODE_COMMENT_MIRROR_OK "$code_comment" || MODE_FAIL=1
      emit OPS_WRITE_STATEMENTS "$write_statements" || MODE_FAIL=1

      [ "$mirror_scope" = "1" ] || MODE_FAIL=1
      [ "${ops_rel404:-0}" -ge 1 ] || MODE_FAIL=1
      [ "${ident_rel404:-0}" -ge 1 ] || MODE_FAIL=1
      [ "$code_comment" = "1" ] || MODE_FAIL=1
      [ "${write_statements:-1}" = "0" ] || MODE_FAIL=1
      finish_artifact "$OUT_DIR/R5-ops-docs.txt"
      ;;

    r6)
      BUILD_LOG="$WORK/build.log"
      test_db_env
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$BUILD_LOG" 2>&1
      build_rc=$?
      [ "$build_rc" -ne 0 ] && { tail -n 20 "$BUILD_LOG" | sed 's/^/# build /' | tee -a "$BODY"; MODE_FAIL=1; }

      TEST_LOG="$WORK/r6-test.log"
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run 'TestTechCapability3343' -count=1 -v
        echo "handlers_rc=$?"
        heavy go test ./services -run 'TestFunctionalRoleRemoveIdempotent3343' -count=1 -v
        echo "services_rc=$?"
      ) > "$TEST_LOG" 2>&1
      test_rc=0
      grep -q '^handlers_rc=0$' "$TEST_LOG" || test_rc=1
      grep -q '^services_rc=0$' "$TEST_LOG" || test_rc=1
      strip_ansi "$TEST_LOG" > "$TEST_LOG.clean"
      grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^handlers_rc=|^services_rc=' "$TEST_LOG.clean" \
        | sed 's/^/# R6 /' | tee -a "$BODY" | tail -16
      [ "$test_rc" -ne 0 ] && MODE_FAIL=1

      # `--- PASS` 行：2 个 handler 用例 + 1 个顶层 services 用例 + 4 个 services 子用例 = 7。
      # 子用例缩进（`    --- PASS:`）也计入（Run 的嵌套输出）。
      cases="$(grep -cE '^[[:space:]]*--- PASS: ' "$TEST_LOG.clean" | tr -d ' ')"
      cases="${cases:-0}"

      emit BUILD_RC "$build_rc" || MODE_FAIL=1
      emit TEST_RC "$test_rc" || MODE_FAIL=1
      emit TEST_CASES "$cases" || MODE_FAIL=1

      [ "$build_rc" = "0" ] || MODE_FAIL=1
      [ "$test_rc" = "0" ] || MODE_FAIL=1
      [ "$cases" -ge 7 ] || MODE_FAIL=1
      finish_artifact "$OUT_DIR/R6-build.txt"
      ;;
  esac
}

if [ "$MODE" = "all" ]; then
  overall=0
  for pass in 1 2; do
    for mode in r1 r2 r3 r4 r5 r6; do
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
