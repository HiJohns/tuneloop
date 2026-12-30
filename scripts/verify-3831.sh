#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3831.sh — evidence runner for #3831
#   #3161 R8 用例对齐 #3561 证件照删除守卫（in_lease 删除 409/40900 零副作用 +
#   合法替换上传失效 + 既存订单仍豁免续期）
#
# 用法：bash scripts/verify-3831.sh <r1|r2|all> [row ...]
#   r1  docs/evidence/3831/R1-r8-guard-renewal.txt
#       Go handler 定向测试 TestIdentity3161R8ExistingOrderExempt：
#       在租删除被守卫拦截（409/40900，零写库），合法替换上传使实名失效，
#       订单行不变，续期仍 20000
#   r2  docs/evidence/3831/R2-regression.txt
#       Go handler 定向回归：TestIdentity3161R1..R8（8）+ TestIdPhotoDeleteGuard3561 /
#       TestIdPhotoDeleteWithdrawsPending3561（2）全部通过 + go build ./...
#   all 顺序生成 r1/r2 并统一对账回写 RESULT 行
#
# 约定（#3046）：首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
# （verify_lib_finish 对账；token 唯一源 = docs/evidence/3831/plan.md）。
# 重命令（go test / go build）逐条经 heavy-run.sh --scope host 持锁；只跑 -run
# 定向用例，不跑全量 go test ./...。测试库由 POSTGRES_* / TUNELOOP_TEST_DB 提供。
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
      echo "usage: bash scripts/verify-3831.sh <r1|r2|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3831.sh <r1|r2|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3831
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

export FIX_REF="${FIX_REF:-HEAD}"

test_db_env() {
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

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok_in() { # tok_in <log> <NAME>
  local log="$1" name="$2" v
  v="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9-]+" "$log" 2>/dev/null \
    | grep -oE "${name}=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "$v"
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
    r1) printf '%s\n' "$OUT_DIR/R1-r8-guard-renewal.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-regression.txt" ;;
  esac
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      test_db_env
      local log="$WORK/r1-go-test.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestIdentity3161R8ExistingOrderExempt$' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$WORK/r1-clean.log"
      info "go test ./handlers -run '^TestIdentity3161R8ExistingOrderExempt\$' exit=$rc"
      grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$WORK/r1-clean.log" \
        | sed 's/^/# r1 /' | tail -20 || true

      local tokens=(
        EXISTING_ORDER_DELETE_BLOCKED
        EXISTING_ORDER_PHOTO_UNCHANGED
        EXISTING_ORDER_REPLACE_INVALIDATED
        EXISTING_ORDER_ROW_UNCHANGED
        EXISTING_ORDER_RENEWAL_CODE
        EXISTING_ORDER_PAY_GATE_EXIT
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok_in "$WORK/r1-clean.log" "$token")"
        if [ -z "$v" ]; then
          echo "MISSING_TOKEN:$token" >&2
          failed=1
          continue
        fi
        emit "$token" "$v"
      done
      expect EXISTING_ORDER_DELETE_BLOCKED "$(tok_in "$WORK/r1-clean.log" EXISTING_ORDER_DELETE_BLOCKED)" 1 || failed=1
      expect EXISTING_ORDER_PHOTO_UNCHANGED "$(tok_in "$WORK/r1-clean.log" EXISTING_ORDER_PHOTO_UNCHANGED)" 1 || failed=1
      expect EXISTING_ORDER_REPLACE_INVALIDATED "$(tok_in "$WORK/r1-clean.log" EXISTING_ORDER_REPLACE_INVALIDATED)" 1 || failed=1
      expect EXISTING_ORDER_ROW_UNCHANGED "$(tok_in "$WORK/r1-clean.log" EXISTING_ORDER_ROW_UNCHANGED)" 1 || failed=1
      expect EXISTING_ORDER_RENEWAL_CODE "$(tok_in "$WORK/r1-clean.log" EXISTING_ORDER_RENEWAL_CODE)" 20000 || failed=1
      expect EXISTING_ORDER_PAY_GATE_EXIT "$(tok_in "$WORK/r1-clean.log" EXISTING_ORDER_PAY_GATE_EXIT)" 0 || failed=1

      emit R1_GO_TEST_EXIT "$rc"
      expect R1_GO_TEST_EXIT "$rc" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# r1 go test failure tail:" >&2
        tail -n 80 "$WORK/r1-clean.log" >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      test_db_env
      local log="$WORK/r2-go-test.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers \
          -run '^(TestIdentity3161R[1-8].*|TestIdPhotoDeleteGuard3561|TestIdPhotoDeleteWithdrawsPending3561)$' \
          -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      strip_ansi "$log" > "$WORK/r2-clean.log"
      info "go test ./handlers -run '^(TestIdentity3161R[1-8].*|TestIdPhotoDeleteGuard3561|TestIdPhotoDeleteWithdrawsPending3561)\$' exit=$rc"
      grep -E '^--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$WORK/r2-clean.log" \
        | sed 's/^/# r2 /' | tail -30 || true

      local id_pass guard_pass
      id_pass="$(grep -cE '^--- PASS: TestIdentity3161R[1-8]' "$WORK/r2-clean.log" || true)"
      guard_pass="$(grep -cE '^--- PASS: (TestIdPhotoDeleteGuard3561|TestIdPhotoDeleteWithdrawsPending3561) ' "$WORK/r2-clean.log" || true)"
      id_pass="${id_pass:-0}"
      guard_pass="${guard_pass:-0}"

      emit R2_GO_TEST_EXIT "$rc"
      emit R2_IDENTITY_R_PASS_COUNT "$id_pass"
      emit R2_DELETE_GUARD_PASS_COUNT "$guard_pass"
      expect R2_GO_TEST_EXIT "$rc" 0 || failed=1
      expect R2_IDENTITY_R_PASS_COUNT "$id_pass" 8 || failed=1
      expect R2_DELETE_GUARD_PASS_COUNT "$guard_pass" 2 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# r2 go test failure tail:" >&2
        tail -n 80 "$WORK/r2-clean.log" >&2 || true
      fi

      local build_log="$WORK/r2-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      info "go build ./... exit=$build_rc"
      emit R2_BUILD_EXIT "$build_rc"
      expect R2_BUILD_EXIT "$build_rc" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# r2 go build failure tail:" >&2
        tail -n 40 "$build_log" >&2 || true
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
