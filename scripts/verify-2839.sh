#!/usr/bin/env bash
# verify-2839.sh — Evidence Contract 执行器（#2839 台账行 IAM 业务 404 收敛）。
#
# 用法：bash scripts/verify-2839.sh <r1|r2|r3|r4>
#
#   r1 → docs/evidence/2839/R1-client-typed-404.txt  （PurgeUserWithToken 类型化 404）
#   r2 → docs/evidence/2839/R2-ledger-resolve.txt    （业务 404 → 台账 resolved）
#   r3 → docs/evidence/2839/R3-keep-open.txt         （403/5xx/transport 404 保持 open）
#   r4 → docs/evidence/2839/R4-doc-contract.txt      （运维文档 D5 修订）
#
# 首行 provenance（build/commit/dirty），其余行为 KEY=VALUE，末行 RESULT: PASS|FAIL。
# 重命令（go test）经 scripts/heavy-run.sh 持 host 锁（#2651）。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2839
EDIR="docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/evidence-$ISSUE"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    echo "Usage: bash scripts/verify-2839.sh r1|r2|r3|r4" >&2
    exit 2
    ;;
esac

if ! command -v go >/dev/null 2>&1; then
  echo "INFRA_MISSING:go" >&2
  exit 2
fi

FIX_REF="${FIX_REF:-}"
if [ -z "$FIX_REF" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
[ -n "$FIX_REF" ] || FIX_REF="$(git rev-parse HEAD)"
COMMIT="$(git rev-parse "$FIX_REF")"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

mkdir -p "$EDIR" "$SCRATCH"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-3600}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  if [ -z "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    echo false
  else
    echo true
  fi
}

header() { mkdir -p "$(dirname "$1")"; printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)" > "$1"; }
token_is() { grep -Fxq "$2=$3" "$1"; }
assert_token() { local a="$1" t="$2" w="$3" f="${4:-0}"; if token_is "$a" "$t" "$w"; then echo "$f"; else echo $((f + 1)); fi; }

collect_tokens() { grep -oE "$3" "$2" 2>/dev/null | sort -u >> "$1" || true; }

finish() {
  local artifact="$1" row="$2" fails="$3"
  if [ "$fails" = "0" ] && [ "$(dirty_flag)" = "false" ]; then
    printf '%s_OK=1\n' "$row" >> "$artifact"
    printf '# RESULT=PASS\n' >> "$artifact"
    echo "ARTIFACT:$artifact"
    sed -n '2,$p' "$artifact" | sed 's/^/  /'
    echo "RESULT: PASS"
    return 0
  fi
  printf '# RESULT=FAIL (FAIL=%s dirty=%s)\n' "$fails" "$(dirty_flag)" >> "$artifact"
  echo "ARTIFACT:$artifact"
  sed -n '2,$p' "$artifact" | sed 's/^/  /'
  echo "RESULT: FAIL"
  return 1
}

go_row() { # <artifact> <log> <pkg> <run>
  local artifact="$1" log="$2" pkg="$3" pattern="$4" rc
  ( cd backend && run_heavy go test "$pkg" -run "$pattern" -count=1 -v ) > "$log" 2>&1
  rc=$?
  collect_tokens "$artifact" "$log" '^(CLIENT_[A-Z0-9_]+|PURGED|RESOLVED_IAM_NOT_FOUND|LEDGER_STATUS_RESOLVED|RESOLVED_BY_PREFIX|FAILED_RESOLVED_FLAG|NOTES_HAS_ID|SECOND_LIST_ABSENT|FORBIDDEN_OPEN|SERVER_ERROR_OPEN|TRANSPORT_404_OPEN|R3_RESOLVED_COUNT|R3_MISMATCH)=.*'
  echo "$rc"
}

row_r1() {
  local artifact="$EDIR/R1-client-typed-404.txt" log="$SCRATCH/r1.log" fails=0 rc
  header "$artifact"
  rc="$(go_row "$artifact" "$log" ./services '^TestPurgeUserWithToken2839$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for pair in CLIENT_STATUS=404 CLIENT_OP=PurgeUserWithToken CLIENT_ENDPOINT_MISSING=0 CLIENT_PLAIN_404_ENDPOINT_MISSING=1; do
    fails="$(assert_token "$artifact" "${pair%%=*}" "${pair#*=}" "$fails")"
  done
  finish "$artifact" R1 "$fails"
}

row_r2() {
  local artifact="$EDIR/R2-ledger-resolve.txt" log="$SCRATCH/r2.log" fails=0 rc
  header "$artifact"
  rc="$(go_row "$artifact" "$log" ./handlers '^TestIAMOrphanPurgeLedgerNotFound2839$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for pair in PURGED=0 RESOLVED_IAM_NOT_FOUND=1 LEDGER_STATUS_RESOLVED=1 RESOLVED_BY_PREFIX=1 \
              FAILED_RESOLVED_FLAG=1 NOTES_HAS_ID=1 SECOND_LIST_ABSENT=1; do
    fails="$(assert_token "$artifact" "${pair%%=*}" "${pair#*=}" "$fails")"
  done
  finish "$artifact" R2 "$fails"
}

row_r3() {
  local artifact="$EDIR/R3-keep-open.txt" log="$SCRATCH/r3.log" fails=0 rc
  header "$artifact"
  rc="$(go_row "$artifact" "$log" ./handlers '^TestIAMOrphanPurgeLedgerKeepOpen2839$')"
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for pair in FORBIDDEN_OPEN=1 SERVER_ERROR_OPEN=1 TRANSPORT_404_OPEN=1 R3_RESOLVED_COUNT=0 R3_MISMATCH=0; do
    fails="$(assert_token "$artifact" "${pair%%=*}" "${pair#*=}" "$fails")"
  done
  finish "$artifact" R3 "$fails"
}

row_r4() {
  local artifact="$EDIR/R4-doc-contract.txt" fails=0
  local doc="$ROOT/docs/ops/pending-user-orphan-cleanup.md"
  header "$artifact"

  local rule=0 forbidden=0 transport=0
  grep -q 'iam-not-found' "$doc" && rule=1
  grep -q '403' "$doc" && grep -q '台账行仍保持' "$doc" && forbidden=1
  grep -q 'transport 404' "$doc" && transport=1

  printf 'DOC_IAM_NOT_FOUND_RULE=%d\n' "$rule" >> "$artifact"
  printf 'DOC_403_KEEP_OPEN=%d\n' "$forbidden" >> "$artifact"
  printf 'DOC_TRANSPORT_404_KEEP_OPEN=%d\n' "$transport" >> "$artifact"

  [ "$rule" = "1" ] || fails=$((fails + 1))
  [ "$forbidden" = "1" ] || fails=$((fails + 1))
  [ "$transport" = "1" ] || fails=$((fails + 1))
  finish "$artifact" R4 "$fails"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
esac
