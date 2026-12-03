#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2681.sh — #2681 判定顺序修正的证据生成器
#
# 用法: bash scripts/verify-2681.sh {r1|r2|r3|r4|r5|r6}
#   r1..r5  运行 backend/middleware 的表驱动用例 TestGetBusinessRole_RoleMatrix_2681，
#           按行前缀过滤出该行的机器可判定 token 并落 artifact。
#   r6      go build ./... + go vet ./middleware + 定向 go test。
#
# 退出码: 0 = 该行全部 token 与期望一致；1 = 断言不符/命令失败；2 = 用法错误。
set -uo pipefail

ROW="${1:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVID_DIR="$ROOT/docs/evidence/2681"
mkdir -p "$EVID_DIR"

# 一次性测试库口径（#2341）：禁用 jobmaster-postgres 的 dev 库。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$ROOT/tmp/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"

# provenance 锚定本单 fix commit（与 pre-ready P12/P14 同口径）：证据提交后重跑
# 仍保持一致，不因 HEAD 后移（docs(evidence) 提交）而漂移。
COMMIT="$(git -C "$ROOT" log --format=%H --grep="^fix(issue-2681)" -1 2>/dev/null || true)"
[ -n "$COMMIT" ] || COMMIT="$(git -C "$ROOT" rev-parse HEAD)"

case "$ROW" in
  r1) ARTIFACT="$EVID_DIR/R1-role-matrix.txt"; CASES="R1_STAFF_MERCHANT_ROOT R1_WORKER_MERCHANT_ROOT" ;;
  r2) ARTIFACT="$EVID_DIR/R2-merchant-admin.txt"; CASES="R2_OWNER_MERCHANT_ROOT R2_ADMIN_MERCHANT_ROOT" ;;
  r3) ARTIFACT="$EVID_DIR/R3-site-admin.txt"; CASES="R3_ADMIN_SITE" ;;
  r4) ARTIFACT="$EVID_DIR/R4-site-member.txt"; CASES="R4_STAFF_SITE R4_WORKER_SITE" ;;
  r5) ARTIFACT="$EVID_DIR/R5-existing-semantics.txt"; CASES="R5_NAMESPACE_ADMIN R5_FN_NAMESPACE_ADMIN R5_EMPTY_TENANT R5_PLATFORM_STAFF R5_USER R5_EMPTY_ROLE" ;;
  r6) ARTIFACT="$EVID_DIR/R6-build-test.txt" ;;
  *) echo "usage: bash scripts/verify-2681.sh {r1|r2|r3|r4|r5|r6}" >&2; exit 2 ;;
esac

provenance() {
  local short dirty
  short="$(git -C "$ROOT" rev-parse --short=7 "$COMMIT")"
  # 证据目录 / tmp / 未跟踪的 prepare.sh 软链接不算 dirty（否则重跑即 dirty=true）。
  if [ -z "$(git -C "$ROOT" status --porcelain --untracked-files=no -- ':!docs/evidence' ':!tmp' 2>/dev/null)" ]; then
    dirty=false
  else
    dirty=true
  fi
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$COMMIT" "$dirty"
  printf '# issue=2681 row=%s\n' "$ROW"
}

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

WORK_LOG="$(mktemp "${TMPDIR:-/tmp}/verify-2681.XXXXXX")"
trap 'rm -f "$WORK_LOG"' EXIT

rc=0
{
  provenance
  printf '# row=%s # entry=middleware.GetBusinessRole (JWT claims: role/tid/oid/fn_roles)\n' "$ROW"

  case "$ROW" in
    r6)
      run_heavy bash -c 'cd "$1" && go build ./...' _ "$ROOT/backend" >"$WORK_LOG" 2>&1
      build_rc=$?
      run_heavy bash -c 'cd "$1" && go vet ./middleware' _ "$ROOT/backend" >>"$WORK_LOG" 2>&1
      vet_rc=$?
      run_heavy bash -c 'cd "$1" && go test ./middleware -run TestGetBusinessRole -count=1' _ "$ROOT/backend" >>"$WORK_LOG" 2>&1
      test_rc=$?
      tail -n 20 "$WORK_LOG"
      echo "BUILD_EXIT=${build_rc}"
      echo "VET_EXIT=${vet_rc}"
      echo "TARGETED_TEST_EXIT=${test_rc}"
      [ "$build_rc" = "0" ] && [ "$vet_rc" = "0" ] && [ "$test_rc" = "0" ] || rc=1
      ;;

    *)
      run_heavy bash -c 'cd "$1" && go test ./middleware -run TestGetBusinessRole_RoleMatrix_2681 -count=1 -v' _ "$ROOT/backend" >"$WORK_LOG" 2>&1
      test_rc=$?
      # 失败时也把完整输出留在 artifact 里（红绿实证需要可见的 FAIL 行）。
      grep -E '^(BR_CASE=|=== RUN|--- FAIL|--- PASS|FAIL|ok )' "$WORK_LOG" | grep -v '=== RUN' || true
      if [ "$test_rc" != "0" ]; then
        echo "MATRIX_TEST_EXIT=${test_rc}"
        rc=1
      fi

      n=0
      fail=0
      merchant_admin_hits=0
      for case_name in $CASES; do
        line="$(grep -E "^BR_CASE=${case_name} " "$WORK_LOG" | head -1 || true)"
        if [ -z "$line" ]; then
          echo "MISSING_CASE=${case_name}"
          rc=1
          continue
        fi
        got="$(printf '%s\n' "$line" | sed -n 's/.* got=\([^ ]*\) .*/\1/p')"
        ok="$(printf '%s\n' "$line" | sed -n 's/.* ok=\([0-9]*\)$/\1/p')"
        echo "${case_name}=${got}"
        n=$((n + 1))
        [ "$ok" = "1" ] || fail=$((fail + 1))
        [ "$got" = "merchant_admin" ] && merchant_admin_hits=$((merchant_admin_hits + 1))
      done
      echo "MATRIX_CASES=${n}"
      echo "MATRIX_FAIL=${fail}"
      if [ "$ROW" = "r1" ]; then
        # R1 负例：商户直属员工不得出现 merchant_admin（0 次命中才算通过）。
        if [ "$merchant_admin_hits" = "0" ]; then
          echo "R1_NOT_MERCHANT_ADMIN=1"
        else
          echo "R1_NOT_MERCHANT_ADMIN=0"
          rc=1
        fi
      fi
      [ "$fail" = "0" ] || rc=1
      ;;
  esac

  echo "# RESULT=$([ "$rc" = "0" ] && echo PASS || echo FAIL)"
} >"$ARTIFACT" 2>&1

if [ "$rc" = "0" ]; then
  echo "PASS: $ARTIFACT"
else
  echo "FAIL: $ARTIFACT"
fi
exit "$rc"
