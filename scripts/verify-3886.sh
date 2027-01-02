#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3886.sh — evidence runner for #3886
#   GET /api/users/check 在 GORM auto-scope 激活时对同租户/跨租户/零租户
#   已注册用户返回 exists=true，same_tenant / merchant_name / 掩码字段正确。
#
# 用法：bash scripts/verify-3886.sh <r1|r2|all> [row ...]
#   r1  docs/evidence/3886/R1-autoscope-checks.txt
#       go test 定向（真实 gin 路由 + GORM auto-scope 激活自证）
#   r2  docs/evidence/3886/R2-regression-build.txt
#       go build ./... + 既有 TestCheckUserExists* 定向回归
#   all 顺序生成 r1/r2 并统一对账回写 RESULT 行
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 =
# docs/evidence/3886/plan.md；重命令经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2); shift ;;
    *)
      echo "usage: bash scripts/verify-3886.sh <r1|r2|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3886.sh <r1|r2|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3886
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

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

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
    r1) printf '%s\n' "$OUT_DIR/R1-autoscope-checks.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-regression-build.txt" ;;
  esac
}

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  # Baseline 20270102001 重复迁移（#3876 identity_review_merged_3876 与
  # #3880 order_payment_records_combine_out_trade_no 同版本）会让测试模板
  # 迁移链初始化触发 golang-migrate duplicate 失败；二者都存在时只在临时
  # 快照里剔除非本单目标的 #3880 迁移，不改仓库文件、不影响断言语义。
  if [ -z "${MIGRATION_PATH:-}" ]; then
    local mig_snapshot="$WORK/migrations"
    mkdir -p "$mig_snapshot"
    cp "$REPO"/backend/database/migrations/*.sql "$mig_snapshot"/ 2>/dev/null || true
    if [ -f "$mig_snapshot/20270102001_identity_review_merged_3876.up.sql" ] && \
       [ -f "$mig_snapshot/20270102001_order_payment_records_combine_out_trade_no.up.sql" ]; then
      rm -f "$mig_snapshot"/20270102001_order_payment_records_combine_out_trade_no.*
    fi
    export MIGRATION_PATH="$mig_snapshot"
  fi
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
      run_go_test_row r1 '^TestCheckUserExistsAutoScope3886$' \
        R1_AUTOSCOPE_ACTIVE R1_SAME_TENANT_EXISTS R1_SAME_TENANT_FLAG \
        R1_CROSS_TENANT_EXISTS R1_CROSS_TENANT_FLAG R1_CROSS_MERCHANT_NAME_OK \
        R1_ZERO_TENANT_EXISTS R1_ZERO_TENANT_FLAG R1_MISSING_EXISTS || failed=1
      local clean="$WORK/clean-r1.log"
      local v
      for pair in \
        R1_AUTOSCOPE_ACTIVE:1 R1_SAME_TENANT_EXISTS:1 R1_SAME_TENANT_FLAG:1 \
        R1_CROSS_TENANT_EXISTS:1 R1_CROSS_TENANT_FLAG:0 R1_CROSS_MERCHANT_NAME_OK:1 \
        R1_ZERO_TENANT_EXISTS:1 R1_ZERO_TENANT_FLAG:0 R1_MISSING_EXISTS:0; do
        v="$(tok "$clean" "${pair%%:*}")"
        expect "${pair%%:*}" "$v" "${pair##*:}" || failed=1
      done
      return "$failed"
      ;;
    r2)
      go_env
      local build_log="$WORK/r2-build.log" build_rc=0 test_log="$WORK/r2-test.log" test_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run 'TestCheckUserExists' -count=1 -timeout 10m
      ) > "$test_log" 2>&1 || test_rc=$?
      local build_exit=0 test_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      [ "$test_rc" -eq 0 ] || test_exit=1
      info "r2 go_build_rc=$build_rc go_test_rc=$test_rc"
      emit R2_GO_BUILD_EXIT "$build_exit"
      emit R2_REGRESSION_EXIT "$test_exit"
      expect R2_GO_BUILD_EXIT "$build_exit" 0 || failed=1
      expect R2_REGRESSION_EXIT "$test_exit" 0 || failed=1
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
  for m in r1 r2; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2; do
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
