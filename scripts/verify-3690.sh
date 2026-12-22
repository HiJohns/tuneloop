#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3690.sh — evidence runner for #3690
#   批量导入网点 IAM-first（商户锚 + 用户 token/operator + IAM org_id + 行级失败 + 补偿 + dry-run）
#
# 用法：bash scripts/verify-3690.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3690/R1-bulk-import-iam-first.txt
#       Go handler 真实路由：dry-run 无副作用、顶层/子行 parent、IAM org_id、token/operator、tenant 锚
#   r2  docs/evidence/3690/R2-bulk-import-iam-failures.txt
#       Go handler 真实路由：IAM 400/403/409 行级失败、本地不落行、created/failed 计数、成功行不受影响
#   r3  docs/evidence/3690/R3-bulk-import-compensation.txt
#       Go handler 真实路由：本地落库失败补偿删除 IAM 组织；补偿失败 CRITICAL + 行 reason 标注
#   r4  docs/evidence/3690/R4-regression-docs.txt
#       go build ./... + #3260/#2266/#2649 定向回归 + check-test-fixtures + docs/spec/api/api.md §4.5.4
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3690/plan.md）。
#   * 重命令（go test/build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3690.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3690.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3690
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

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3690}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3690}"
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3690}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE"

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
    r1) printf '%s\n' "$OUT_DIR/R1-bulk-import-iam-first.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-bulk-import-iam-failures.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-bulk-import-compensation.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-regression-docs.txt" ;;
  esac
}

run_go_row() { # run_go_row <row> <test-regex> <token-prefix> <expected-list-file> ; writes body to stdout
  local row="$1" regex="$2" prefix="$3" expected_file="$4"
  local failed=0
  local log="$WORK/$row-go.log" rc=0
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$regex" -count=1 -v
  ) > "$log" 2>&1 || rc=$?
  info "$row go_test_exit=$rc"
  local tokens_file="$WORK/$row-tokens.txt"
  strip_ansi "$log" | grep -oE "^${prefix}[A-Z0-9_]+=[0-9-]+$" > "$tokens_file" || true
  while IFS=$'\t' read -r name want; do
    [ -n "$name" ] || continue
    local v
    v="$(tok "$tokens_file" "$name")"
    emit "$name" "$v"
    expect "$name" "$v" "$want" || failed=1
  done < "$expected_file"
  local exit_token=0
  [ "$rc" -eq 0 ] || exit_token=1
  emit "${prefix}TEST_EXIT" "$exit_token"
  expect "${prefix}TEST_EXIT" "$exit_token" 0 || failed=1
  [ "$rc" = "0" ] || failed=1
  if [ "$rc" -ne 0 ]; then
    echo "# go test failure tail:" >&2
    strip_ansi "$log" | tail -n 100 >&2 || true
  fi
  return "$failed"
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      cat > "$WORK/r1-expected.tsv" <<'TSV'
BULK_IAM_HTTP	200
BULK_IAM_DRYRUN_HTTP	200
BULK_IAM_DRYRUN_CREATED	2
BULK_IAM_DRYRUN_FAILED	0
BULK_IAM_DRYRUN_DB_ROWS	0
BULK_IAM_DRYRUN_CREATE_CALLS	0
BULK_IAM_DRYRUN_MATCHES_RUN	1
BULK_IAM_CREATED	2
BULK_IAM_FAILED	0
BULK_IAM_DB_ROWS	2
BULK_IAM_ORG_ID_FROM_IAM	2
BULK_IAM_TOP_PARENT_ANCHOR_OK	1
BULK_IAM_CHILD_PARENT_ORG_OK	1
BULK_IAM_USER_TOKEN_OK	1
BULK_IAM_OPERATOR_ID_OK	1
BULK_IAM_SITE_TENANT_ANCHOR_OK	1
TSV
      run_go_row r1 '^TestBulkImportOrgs_IAMFirst_3690$' BULK_IAM_ "$WORK/r1-expected.tsv"
      ;;
    r2)
      cat > "$WORK/r2-expected.tsv" <<'TSV'
BULK_IAMFAIL_HTTP	200
BULK_IAMFAIL_TOTAL	4
BULK_IAMFAIL_CREATED	1
BULK_IAMFAIL_FAILED	3
BULK_IAMFAIL_DB_ROWS	1
BULK_IAMFAIL_REJECTED_DB_ROWS	0
BULK_IAMFAIL_DETAIL_ACTION_OK	1
BULK_IAMFAIL_REASON_NONEMPTY	1
BULK_IAMFAIL_CREATE_ATTEMPTS	4
BULK_IAMFAIL_OK_ORG_ID_FROM_IAM	1
TSV
      run_go_row r2 '^TestBulkImportOrgs_IAMFailure_3690$' BULK_IAMFAIL_ "$WORK/r2-expected.tsv"
      ;;
    r3)
      cat > "$WORK/r3-expected.tsv" <<'TSV'
BULK_COMP_OK_HTTP	200
BULK_COMP_OK_CREATED	0
BULK_COMP_OK_FAILED	1
BULK_COMP_OK_DB_ROWS	0
BULK_COMP_OK_DELETE_CALLS	1
BULK_COMP_OK_DELETE_PATH_OK	1
BULK_COMP_OK_REMOTE_ORGS	0
BULK_COMP_ERR_LOGGED	1
BULK_COMP_ERR_ROW_FAILED	1
BULK_COMP_ERR_REMOTE_ORGS	1
BULK_COMP_ERR_REASON_RECORDED	1
TSV
      run_go_row r3 '^TestBulkImportOrgs_LocalFailureCompensation_3690$' BULK_COMP_ "$WORK/r3-expected.tsv"
      ;;
    r4)
      local failed=0
      local build_log="$WORK/r4-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r4 go_build_exit=$build_rc"
      emit REGRESSION_BUILD_EXIT "$build_exit"
      expect REGRESSION_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 40 "$build_log" >&2 || true
      fi

      local reg_log="$WORK/r4-regression.log" reg_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -count=1 -v \
          -run '^(TestSiteTypeBulkImport_3260|TestSiteTypeCreate_3260|TestSiteTypeUpdate_3260|TestCreateSite_AnchorIsMerchantOrg_2266|TestCreateSite_OrphanOrgCompensation_2649)$'
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r4 regression_test_exit=$reg_rc"
      emit REGRESSION_TEST_EXIT "$reg_exit"
      expect REGRESSION_TEST_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# regression test failure tail:" >&2
        strip_ansi "$reg_log" | tail -n 100 >&2 || true
      fi
      local tokens_file="$WORK/r4-tokens.txt"
      strip_ansi "$reg_log" | grep -oE '^(IMPORT_|TEMPLATE_)[A-Z0-9_]+=[0-9-]+$' > "$tokens_file" || true
      cat > "$WORK/r4-expected.tsv" <<'TSV'
IMPORT_ACCEPT_ROWS	3
IMPORT_ACCEPT_TYPES_DIRECT	3
IMPORT_REJECT_ROWS	4
IMPORT_REJECT_DB_ROWS	0
IMPORT_REJECT_REASON_OK	1
IMPORT_NO_DOWNGRADE_FAILED	1
IMPORT_DRYRUN_DOWNGRADE_FAILED	1
IMPORT_DRYRUN_MATCHES_RUN	1
IMPORT_DRYRUN_IAM_CALLS	0
IMPORT_ACCEPT_ORG_IDS_FROM_IAM	3
IMPORT_ACCEPT_PARENT_ANCHOR_OK	1
TEMPLATE_TYPE_DIRECT_ONLY	1
TSV
      while IFS=$'\t' read -r name want; do
        [ -n "$name" ] || continue
        local v
        v="$(tok "$tokens_file" "$name")"
        emit "$name" "$v"
        expect "$name" "$v" "$want" || failed=1
      done < "$WORK/r4-expected.tsv"

      local guard_log="$WORK/r4-fixture-guard.log" guard_rc=0
      bash "$REPO/scripts/check-test-fixtures.sh" > "$guard_log" 2>&1 || guard_rc=$?
      local guard_exit=0
      [ "$guard_rc" -eq 0 ] || guard_exit=1
      info "r4 fixture_guard_exit=$guard_rc"
      emit FIXTURE_GUARD_EXIT "$guard_exit"
      expect FIXTURE_GUARD_EXIT "$guard_exit" 0 || failed=1
      if [ "$guard_rc" -ne 0 ]; then
        echo "# fixture guard output tail:" >&2
        tail -n 30 "$guard_log" >&2 || true
      fi

      local api_doc="docs/spec/api/api.md"
      local doc_iam_first=0 doc_parent_anchor=0 doc_row_failure=0 doc_dryrun=0
      if grep -Fq 'POST /api/admin/bulk-import/organizations' "$api_doc" && grep -Fq 'CreateOrganizationWithToken' "$api_doc"; then
        doc_iam_first=1
      fi
      if grep -Fq 'parent_id' "$api_doc" && grep -Fq '商户根 org' "$api_doc"; then
        doc_parent_anchor=1
      fi
      if grep -Fq 'failed' "$api_doc" && grep -Fq '不落行' "$api_doc" && grep -Fq '补偿' "$api_doc"; then
        doc_row_failure=1
      fi
      if grep -Fq 'dry_run' "$api_doc" && grep -Fq '不调用 IAM' "$api_doc"; then
        doc_dryrun=1
      fi
      emit DOC_BULK_IMPORT_IAM_FIRST "$doc_iam_first"
      emit DOC_BULK_IMPORT_PARENT_ANCHOR "$doc_parent_anchor"
      emit DOC_BULK_IMPORT_ROW_FAILURE "$doc_row_failure"
      emit DOC_BULK_IMPORT_DRYRUN "$doc_dryrun"
      expect DOC_BULK_IMPORT_IAM_FIRST "$doc_iam_first" 1 || failed=1
      expect DOC_BULK_IMPORT_PARENT_ANCHOR "$doc_parent_anchor" 1 || failed=1
      expect DOC_BULK_IMPORT_ROW_FAILURE "$doc_row_failure" 1 || failed=1
      expect DOC_BULK_IMPORT_DRYRUN "$doc_dryrun" 1 || failed=1
      local docs_exit=0
      [ "$failed" -eq 0 ] || docs_exit=1
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect DOCS_CHECK_EXIT "$docs_exit" 0 || failed=1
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
