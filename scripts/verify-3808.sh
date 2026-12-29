#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3808.sh — evidence runner for #3808
#   商户 AddMember new_users 命中既有 IAM 账号拒绝 / 本地 users.id 映射
#
# 用法：bash scripts/verify-3808.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3808/R1-existing-account-reject.txt
#       go test 定向：跨商户既有 IAM 账号 409/40904 零写；本地无行 409/40902 零写
#   r2  docs/evidence/3808/R2-local-id-mapping-resume.txt
#       go test 定向：同商户续做/直绑 IAM sub 成员写本地 users.id、IAM 主体 iam_sub；
#       本地无行直绑 fail-closed 409/40911
#   r3  docs/evidence/3808/R3-regression-build.txt
#       go build ./... + 既有 #3136/#3149/#3233 W2 定向回归
#   r4  docs/evidence/3808/R4-doc-sync.txt
#       只读文档静态审计（docs/spec/api/api.md §12.3.5.2）
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 =
# docs/evidence/3808/plan.md；重命令经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4); shift ;;
    *)
      echo "usage: bash scripts/verify-3808.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3808.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3808
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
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

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() { # tok <tokens-file> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-existing-account-reject.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-local-id-mapping-resume.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-regression-build.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-doc-sync.txt" ;;
  esac
}

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3808}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3808}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

run_go_test_row() { # run_go_test_row <row> <test-regex> <tokens...>
  local row="$1" regex="$2"
  shift 2
  local failed=0
  local log="$WORK/$row-test.log" rc=0
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$regex" -count=1 -v -timeout 10m
  ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$WORK/clean-$row.log"
  info "$row go_test_rc=$rc"
  local token v
  for token in "$@"; do
    v="$(tok "$WORK/clean-$row.log" "$token")"
    emit "$token" "$v"
  done
  local test_exit=0
  [ "$rc" -eq 0 ] || test_exit=1
  emit "${row^^}_GO_TEST_EXIT" "$test_exit"
  expect "${row^^}_GO_TEST_EXIT" "$test_exit" 0 || failed=1
  if [ "$rc" -ne 0 ]; then
    echo "# $row go test failure tail:" >&2
    tail -n 120 "$WORK/clean-$row.log" >&2 || true
  fi
  return "$failed"
}

run_row() {
  local row="$1" failed=0
  case "$row" in
    r1)
      go_env
      run_go_test_row r1 '^TestMerchantAddMemberExistingIAMReject3808$' \
        R1_CROSS_MERCHANT_STATUS R1_CROSS_MERCHANT_CODE R1_CROSS_MERCHANT_MEMBERS \
        R1_CROSS_MERCHANT_IAM_WRITES R1_CROSS_MERCHANT_USER_UNTOUCHED R1_CROSS_MERCHANT_AUDIT \
        R1_NO_LOCAL_ROW_STATUS R1_NO_LOCAL_ROW_CODE R1_NO_LOCAL_ROW_USERS \
        R1_NO_LOCAL_ROW_MEMBERS R1_NO_LOCAL_ROW_IAM_WRITES || failed=1
      local clean="$WORK/clean-r1.log"
      local v
      for pair in \
        R1_CROSS_MERCHANT_STATUS:409 R1_CROSS_MERCHANT_CODE:40904 \
        R1_CROSS_MERCHANT_MEMBERS:0 R1_CROSS_MERCHANT_IAM_WRITES:0 \
        R1_CROSS_MERCHANT_USER_UNTOUCHED:1 R1_CROSS_MERCHANT_AUDIT:1 \
        R1_NO_LOCAL_ROW_STATUS:409 R1_NO_LOCAL_ROW_CODE:40902 \
        R1_NO_LOCAL_ROW_USERS:0 R1_NO_LOCAL_ROW_MEMBERS:0 \
        R1_NO_LOCAL_ROW_IAM_WRITES:0; do
        v="$(tok "$clean" "${pair%%:*}")"
        expect "${pair%%:*}" "$v" "${pair##*:}" || failed=1
      done
      return "$failed"
      ;;
    r2)
      go_env
      run_go_test_row r2 '^TestMerchantAddMemberLocalIDMapping3808$' \
        R2_SAME_MERCHANT_STATUS R2_SAME_MERCHANT_CODE R2_SAME_MERCHANT_MEMBERS \
        R2_SAME_MERCHANT_MEMBER_LOCAL_ID R2_SAME_MERCHANT_BIND_IAM_SUB R2_SAME_MERCHANT_LOCAL_ACTIVE \
        R2_DIRECT_IAM_SUB_STATUS R2_DIRECT_IAM_SUB_MEMBER_LOCAL_ID \
        R2_MISSING_LOCAL_STATUS R2_MISSING_LOCAL_MEMBERS R2_MISSING_LOCAL_IAM_WRITES || failed=1
      local clean="$WORK/clean-r2.log"
      local v
      for pair in \
        R2_SAME_MERCHANT_STATUS:201 R2_SAME_MERCHANT_CODE:20100 \
        R2_SAME_MERCHANT_MEMBERS:1 R2_SAME_MERCHANT_MEMBER_LOCAL_ID:1 \
        R2_SAME_MERCHANT_BIND_IAM_SUB:1 R2_SAME_MERCHANT_LOCAL_ACTIVE:1 \
        R2_DIRECT_IAM_SUB_STATUS:201 R2_DIRECT_IAM_SUB_MEMBER_LOCAL_ID:1 \
        R2_MISSING_LOCAL_STATUS:409 R2_MISSING_LOCAL_MEMBERS:0 \
        R2_MISSING_LOCAL_IAM_WRITES:0; do
        v="$(tok "$clean" "${pair%%:*}")"
        expect "${pair%%:*}" "$v" "${pair##*:}" || failed=1
      done
      return "$failed"
      ;;
    r3)
      go_env
      local build_log="$WORK/r3-build.log" build_rc=0 test_log="$WORK/r3-test.log" test_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run 'TestMerchantAddMember.*(3136|3149)|TestCrossMerchant3233MerchantMembers' -count=1 -timeout 10m
      ) > "$test_log" 2>&1 || test_rc=$?
      local build_exit=0 test_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      [ "$test_rc" -eq 0 ] || test_exit=1
      info "r3 go_build_rc=$build_rc go_test_rc=$test_rc"
      emit R3_GO_BUILD_EXIT "$build_exit"
      emit R3_REGRESSION_EXIT "$test_exit"
      expect R3_GO_BUILD_EXIT "$build_exit" 0 || failed=1
      expect R3_REGRESSION_EXIT "$test_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 60 "$build_log" >&2 || true
      fi
      if [ "$test_rc" -ne 0 ]; then
        echo "# regression failure tail:" >&2
        strip_ansi "$test_log" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      local doc="$REPO/docs/spec/api/api.md"
      local section="$WORK/api-section-3808.txt"
      local conflict_reject=0 local_id=0 cross_merchant=0 doc_exit=1
      if [ -r "$doc" ]; then
        awk '/^##### 12\.3\.5\.2 /{f=1} /^##### 12\.3\.5\.3 /{f=0} f' "$doc" > "$section"
        if grep -Fq -- '#3808' "$section" && \
           grep -Fq -- '40902' "$section" && \
           grep -Fq -- '40904' "$section" && \
           grep -Fq -- '不得静默绑定' "$section" && \
           grep -Fq -- '不允许管理员挂接既有账户' "$section" && \
           ! grep -Fq -- '冲突后继续绑定' "$section" && \
           ! grep -Fq -- 'proceeding with binding' "$section"; then
          conflict_reject=1
        fi
        if grep -Fq -- 'users.id' "$section" && grep -Fq -- 'iam_sub' "$section"; then
          local_id=1
        fi
        if grep -Fq -- '40904' "$section" && grep -Fq -- '#3233' "$section" && \
           grep -Fq -- 'resolveIAMSub' "$section" && grep -Fq -- '跨商户' "$section"; then
          cross_merchant=1
        fi
        if [ "$conflict_reject" = "1" ] && [ "$local_id" = "1" ] && [ "$cross_merchant" = "1" ]; then
          doc_exit=0
        fi
      fi
      info "r4 conflict_reject=$conflict_reject local_id=$local_id cross_merchant=$cross_merchant doc_exit=$doc_exit"
      emit R4_API_DOC_CONFLICT_REJECT "$conflict_reject"
      emit R4_API_DOC_LOCAL_ID "$local_id"
      emit R4_API_DOC_CROSS_MERCHANT "$cross_merchant"
      emit R4_DOC_AUDIT_EXIT "$doc_exit"
      expect R4_API_DOC_CONFLICT_REJECT "$conflict_reject" 1 || failed=1
      expect R4_API_DOC_LOCAL_ID "$local_id" 1 || failed=1
      expect R4_API_DOC_CROSS_MERCHANT "$cross_merchant" 1 || failed=1
      expect R4_DOC_AUDIT_EXIT "$doc_exit" 0 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4; do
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

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^(CHECK:.*MISMATCH)' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
