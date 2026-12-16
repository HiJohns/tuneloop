#!/usr/bin/env bash
# verify-2839.sh — Evidence Contract 执行器（#2839 台账行 IAM 业务 404 收敛）。
#
# 用法：bash scripts/verify-2839.sh <r1|r2|r3|r4|selfcheck>
#
#   r1 → docs/evidence/2839/R1-client-typed-404.txt  （PurgeUserWithToken 类型化 404）
#   r2 → docs/evidence/2839/R2-ledger-resolve.txt    （业务 404 → 台账 resolved）
#   r3 → docs/evidence/2839/R3-keep-open.txt         （403/5xx/transport 404 保持 open）
#   r4 → docs/evidence/2839/R4-doc-contract.txt      （运维文档 + 核心 API 规格，Rev 2 D8）
#
# 首行 provenance（build/commit/dirty），其余行为 KEY=VALUE，末行 RESULT: PASS|FAIL。
# #3046/#3125：source scripts/verify-lib.sh；产物首行 verify_lib_provenance、末行 verify_lib_finish 对账；
# selfcheck 只做接线自检（不触发工具链/重命令，不写产物）。
# #3125 R1（fixreview）：provenance 必须**先算到变量**再落盘——直接把
# verify_lib_provenance 重定向进 tracked 产物会在算 dirty 之前截断该文件，
# lib 的 `git status --untracked-files=no` 立刻看到「已跟踪文件被修改」→ 恒 dirty=true。
# 重命令（go test）经 scripts/heavy-run.sh 持 host 锁（#2651）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="b9d26a194295b79071a0eedaded3e04a144ef86d"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

ISSUE=2839
EDIR="docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/evidence-$ISSUE"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|selfcheck) ;;
  *)
    echo "Usage: bash scripts/verify-2839.sh r1|r2|r3|r4|selfcheck" >&2
    exit 2
    ;;
esac

# #3125：接线自检 —— 不执行重命令，只验证 verify-lib 接线（provenance + 合同对账）。
if [ "${MODE:-}" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

if ! command -v go >/dev/null 2>&1; then
  echo "INFRA_MISSING:go" >&2
  exit 2
fi

FIX_REF="${FIX_REF:-}"
if [ -z "$FIX_REF" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
[ -n "$FIX_REF" ] || FIX_REF="$(git rev-parse HEAD)"
COMMIT="$(git rev-parse "$FIX_REF")"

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
  # #2839 Rev 2：证据产物自身（docs/evidence/<N>/）不计入 dirty——它们由本脚本生成/
  # 覆盖，若算进来则每次生成都会被判脏、永远出不了 dirty=false 的 artifact。
  if [ -z "$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence/$ISSUE" 2>/dev/null)" ]; then
    echo false
  else
    echo true
  fi
}

header() {
  # #3125 R1：先算 provenance（干净树口径），再截断/写入 tracked 产物。
  local line
  mkdir -p "$(dirname "$1")"
  line="$(FIX_REF="$COMMIT" verify_lib_provenance "$ISSUE")" || return 2
  printf '%s\n' "$line" > "$1"
}
token_is() { grep -Fxq "$2=$3" "$1"; }
assert_token() { local a="$1" t="$2" w="$3" f="${4:-0}"; if token_is "$a" "$t" "$w"; then echo "$f"; else echo $((f + 1)); fi; }

collect_tokens() { grep -oE "$3" "$2" 2>/dev/null | sort -u >> "$1" || true; }

finish() {
  local artifact="$1" row="$2" fails="$3" rc
  if [ "$fails" = "0" ] && [ "$(dirty_flag)" = "false" ]; then
    printf '%s_OK=1\n' "$row" >> "$artifact"
    verify_lib_finish "$ISSUE" | tee -a "$artifact"
    rc=${PIPESTATUS[0]}
    echo "ARTIFACT:$artifact"
    sed -n '2,$p' "$artifact" | sed 's/^/  /'
    if [ "$rc" = "0" ]; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; fi
    return "$rc"
  fi
  printf '# FAIL=%s dirty=%s\n' "$fails" "$(dirty_flag)" >> "$artifact"
  verify_lib_result fail | tee -a "$artifact"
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
  for pair in CLIENT_STATUS=404 CLIENT_OP=PurgeUserWithToken CLIENT_ENDPOINT_MISSING=0 \
              CLIENT_PLAIN_404_ENDPOINT_MISSING=1 CLIENT_FORBIDDEN_TEXT=1; do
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
  local api_doc="$ROOT/docs/spec/api/api.md"
  header "$artifact"

  local rule=0 forbidden=0 transport=0
  grep -q 'iam-not-found' "$doc" && rule=1
  grep -q '403' "$doc" && grep -q '台账行仍保持' "$doc" && forbidden=1
  grep -q 'transport 404' "$doc" && transport=1

  # Rev 2 D8：核心 API 规格同步（`resolved_iam_not_found` / `failed[].resolved` / D5 例外）。
  # 后两项限定在 purge 端点小节内，避免命中文件其它段落。
  local api_field=0 api_resolved=0 api_d5=0
  local purge_sec="$SCRATCH/r4-purge-section.md"
  awk '/^##### `POST \/api\/admin\/iam-orphans\/purge`/{f=1} f&&/^#### 2\.6\.6/{f=0} f' "$api_doc" > "$purge_sec"
  grep -qF 'resolved_iam_not_found' "$purge_sec" && api_field=1
  grep -qF 'failed[].resolved' "$purge_sec" && api_resolved=1
  if grep -qF 'iam-not-found:' "$purge_sec" && grep -qF 'transport 404' "$purge_sec" && grep -qF '403' "$purge_sec"; then
    api_d5=1
  fi

  printf 'DOC_IAM_NOT_FOUND_RULE=%d\n' "$rule" >> "$artifact"
  printf 'DOC_403_KEEP_OPEN=%d\n' "$forbidden" >> "$artifact"
  printf 'DOC_TRANSPORT_404_KEEP_OPEN=%d\n' "$transport" >> "$artifact"
  printf 'API_DOC_IAM_NOT_FOUND_FIELD=%d\n' "$api_field" >> "$artifact"
  printf 'API_DOC_FAILED_RESOLVED=%d\n' "$api_resolved" >> "$artifact"
  printf 'API_DOC_D5_EXCEPTION=%d\n' "$api_d5" >> "$artifact"

  [ "$rule" = "1" ] || fails=$((fails + 1))
  [ "$forbidden" = "1" ] || fails=$((fails + 1))
  [ "$transport" = "1" ] || fails=$((fails + 1))
  [ "$api_field" = "1" ] || fails=$((fails + 1))
  [ "$api_resolved" = "1" ] || fails=$((fails + 1))
  [ "$api_d5" = "1" ] || fails=$((fails + 1))
  finish "$artifact" R4 "$fails"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
esac
