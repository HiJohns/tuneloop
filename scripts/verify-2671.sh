#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2671.sh — Evidence Contract 执行器（#2671）。
#
# 用法：bash scripts/verify-2671.sh <r1>
#
#   r1 → docs/evidence/2671/R1-name-conflict.txt
#        （SyncOrganizations 在同 tenant 同名纠正场景被 uq_sites_tenant_name 拒绝的负例，
#          含「删索引后同 fixture 会被纠正」的控制组）
#
# 每行产物首行为 provenance：
#   # build=1.0.<short> # commit=<full> # dirty=false
# 并在 artifact 末尾追加可 grep 的 TOKEN=VALUE 断言行。
#
# 环境（可用环境变量覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_local
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="b32233ad33f9054e03ebe3e7a19ed32f60e0715f"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2671
EDIR="docs/evidence/$ISSUE"
# Provenance 锚定到本单最新 fix commit（与 pre-ready P12/P14 同口径）：证据提交后重新生成
# 仍保持一致，不会因 HEAD 后移（docs(evidence) 提交）导致 artifact 与 evidence.json 冲突。
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$ROOT/tmp/gocache}"
mkdir -p "$EDIR" "$TMPDIR" "$GOCACHE" "$ROOT/tmp/evidence-$ISSUE"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

# run_heavy: one heavy command under the host lock (falls back to direct exec).
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

provenance() {
  printf '# build=%s # commit=%s # dirty=%s' "$BUILD" "$COMMIT" "$(dirty_flag)"
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\n' >> "$artifact"
}

# extract_tokens <log> — pull `TOKEN=VALUE` lines emitted by t.Logf/echo.
extract_tokens() {
  local log="$1"
  grep -E '[A-Z][A-Z0-9_]+=' "$log" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Z0-9_]+=' \
    | awk '!seen[$0]++'
}

# R1：目标 tenant 已有同名行时，纠正被 uq_sites_tenant_name 拒绝（tenant/name 均不变），
# 且删索引后同一 fixture 会被纠正（控制组，证明负例不是恒真断言）。
row_r1() {
  local artifact="$EDIR/R1-name-conflict.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers \
      -run '^TestSyncOrganizations_SiteNameConflict_2671$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  [ "$rc" = "0" ] || return 1
  grep -Fq 'INDEX_APPLIED=1' "$artifact" || return 1
  grep -Fq 'HTTP=200' "$artifact" || return 1
  grep -Fq 'CODE=20000' "$artifact" || return 1
  grep -Fq 'DUP_DETAIL_CONFLICTS=1' "$artifact" || return 1
  grep -Fq 'DUP_CORRECTION_TENANT_UNCHANGED=1' "$artifact" || return 1
  grep -Fq 'NAME_STABLE=1' "$artifact" || return 1
  grep -Fq 'ASSERT_BY_ID=1' "$artifact" || return 1
  grep -Fq 'ROWS_WITH_ID=1' "$artifact" || return 1
  grep -Fq 'CONTROL_INDEX_ABSENT=1' "$artifact" || return 1
  grep -Fq 'CONTROL_TENANT_CORRECTED=1' "$artifact" || return 1
  return 0
}

ROW="${1:-}"
case "$ROW" in
  r1) row_r1 ;;
  *)
    echo "usage: $0 <r1>" >&2
    exit 2 ;;
esac

rc=$?
if [ "$rc" = "0" ]; then
  echo "$ROW: PASS"
else
  echo "$ROW: FAIL"
fi
exit "$rc"
