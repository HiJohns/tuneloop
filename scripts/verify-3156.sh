#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3156.sh — evidence runner for #3156
#   存量合并账户 IAM 关系未回溯：linwx1978 缺 merchant_staff（#522 修复仅对新合并生效）
#
# 用法：bash scripts/verify-3156.sh <r1|r2|r3|r4|r5> [<row> ...]
#   r1  docs/evidence/3156/R1-replay-dryrun.txt
#       `ReplayMergedAccountLocal(..., dryRun=true)`：报告 IAM 权威逐 org + 本地 before/after，
#       事务整体回滚后库内仍是 before。
#       → DRYRUN_AUTHORITY_ORGS / DRYRUN_BEFORE_ROLE_USER / DRYRUN_BEFORE_ROLES_COUNT
#         / DRYRUN_CHANGED / DRYRUN_AFTER_ROLE_MERCHANT_STAFF / DRYRUN_AFTER_ROLES_COUNT
#         / DRYRUN_AFTER_HAS_MERCHANT_STAFF / DRYRUN_AFTER_X_OBSOLETE / DRYRUN_PERSISTED / R1_OK
#   r2  docs/evidence/3156/R2-replay-apply-idempotent.txt
#       连续两次 apply：首次落库且审计 1 条；第二次零写入（updated_at 不变、审计仍 1 条）。
#       → APPLY1_CHANGED / APPLY1_AUDIT_ROWS / APPLY1_ROLE_MERCHANT_STAFF / APPLY1_ROLES_COUNT
#         / APPLY1_X_OBSOLETE / APPLY1_MM_ON_Y / APPLY1_MM_ON_X / APPLY2_CHANGED
#         / APPLY2_AUDIT_ROWS / APPLY2_UPDATED_AT_UNCHANGED / R2_OK
#   r3  docs/evidence/3156/R3-fail-closed.txt
#       空 authority / 仅 `member` 关系不迁移；`from==to`、空 sub 显式失败；X 本地行缺失不建行。
#       → NOGRANT_MM_ON_X / NOGRANT_MM_ON_Y / NOGRANT_SKIPPED / NOGRANT_MERCHANT_STAFF
#         / MEMBER_ONLY_GRANT / SELF_REPLAY_EXIT / EMPTY_SUB_EXIT / R3_OK
#   r4  docs/evidence/3156/R4-cli-wiring.txt
#       生产入口 CLI 读 IAM 权威（3 条关系）/ IAM 5xx 不降级且零写入 / 零关系不迁移
#       + `go build ./...` + 编译冒烟。
#       → CLI_DRYRUN_EXIT / CLI_AUTHORITY_ORGS / CLI_DRYRUN_CHANGED / CLI_IAM500_EXIT
#         / CLI_IAM500_WRITES / CLI_NOAUTH_SKIPPED / BUILD_EXIT / COMPILE_SMOKE_EXIT / R4_OK
#   r5  docs/evidence/3156/R5-docs.txt
#       运维手册章节：台账只读 SQL、固定执行顺序（beaconiam 先 apply）、禁写红线、replay 命令。
#       → DOC_LEDGER_SQL / DOC_ORDER_BEACONIAM_FIRST / DOC_PROD_WRITE_BAN / DOC_REPLAY_CMD / R5_OK
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。**兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：
#     生成证据时按 r1→r5 顺序跑完，再跑一遍即可全绿；gate 内五条 affected-cmd 在
#     artifact 已提交的状态下逐条执行，各自 exit 0。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例 + `-run '^$'` 编译冒烟。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`）；不可达时 `go test` 直接非 0（禁 skip）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3156.sh <r1|r2|r3|r4|r5> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3156.sh <r1|r2|r3|r4|r5> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3156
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
FIX_COMMIT_PIN="8f679f4f7895d81f2ddcf8f59a8debd309a68aa0"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3136/#3139/#3152 同口径的 15433 实例），绝不连开发库。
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
  # 本机 /tmp 是 tmpfs（<1GB），Go 链接会 ENOSPC；构建临时目录落到 $HOME。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY=""

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**
# 改动（与 #3139/#3152 同口径），否则 P4 在 gate 内重跑上一个模式会把下一个模式判成 dirty。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

provenance_line() {
  local sha short
  sha="$(verify_lib_commit)" || return 2
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(repo_dirty)"
}

PROVENANCE="$WORK/provenance.txt"
if ! provenance_line > "$PROVENANCE"; then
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3156 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3156 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# check NAME WANT ACTUAL — 记录一行可读的比对结论（不产生 token）。
check() {
  local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then
    info "OK $name=$got"
    return 0
  fi
  info "MISMATCH $name want=$want got=$got"
  return 1
}

MODE_FAIL=0
ARTIFACT=""

run_go_test() { # <label> <run-regex> <logfile>
  local label="$1" selector="$2" log="$3"
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -12
  return $rc
}

case_common_headers() { # <title>
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "$1"
}

row_r1() {
  ARTIFACT="$OUT_DIR/R1-replay-dryrun.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3156 R1：dry-run 报告 IAM 权威 + 本地 before/after，事务整体回滚"

  local rc
  run_go_test "DRYRUN" '^TestReplayMergedAccountDryRun3156$' "$WORK/r1.log"
  rc=$?
  info "go test ./handlers -run '^TestReplayMergedAccountDryRun3156\$' exit=$rc"

  local orgs before_user before_count changed after_role after_count after_staff x_obsolete persisted
  orgs="$(pick DRYRUN_AUTHORITY_ORGS "$WORK/r1.log.clean")"
  before_user="$(pick DRYRUN_BEFORE_ROLE_USER "$WORK/r1.log.clean")"
  before_count="$(pick DRYRUN_BEFORE_ROLES_COUNT "$WORK/r1.log.clean")"
  changed="$(pick DRYRUN_CHANGED "$WORK/r1.log.clean")"
  after_role="$(pick DRYRUN_AFTER_ROLE_MERCHANT_STAFF "$WORK/r1.log.clean")"
  after_count="$(pick DRYRUN_AFTER_ROLES_COUNT "$WORK/r1.log.clean")"
  after_staff="$(pick DRYRUN_AFTER_HAS_MERCHANT_STAFF "$WORK/r1.log.clean")"
  x_obsolete="$(pick DRYRUN_AFTER_X_OBSOLETE "$WORK/r1.log.clean")"
  persisted="$(pick DRYRUN_PERSISTED "$WORK/r1.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check DRYRUN_AUTHORITY_ORGS 3 "$orgs" || ok=0
  check DRYRUN_BEFORE_ROLE_USER 1 "$before_user" || ok=0
  check DRYRUN_BEFORE_ROLES_COUNT 0 "$before_count" || ok=0
  check DRYRUN_CHANGED 1 "$changed" || ok=0
  check DRYRUN_AFTER_ROLE_MERCHANT_STAFF 1 "$after_role" || ok=0
  check DRYRUN_AFTER_ROLES_COUNT 4 "$after_count" || ok=0
  check DRYRUN_AFTER_HAS_MERCHANT_STAFF 1 "$after_staff" || ok=0
  check DRYRUN_AFTER_X_OBSOLETE 1 "$x_obsolete" || ok=0
  check DRYRUN_PERSISTED 0 "$persisted" || ok=0

  emit DRYRUN_AUTHORITY_ORGS "$orgs" || ok=0
  emit DRYRUN_BEFORE_ROLE_USER "$before_user" || ok=0
  emit DRYRUN_BEFORE_ROLES_COUNT "$before_count" || ok=0
  emit DRYRUN_CHANGED "$changed" || ok=0
  emit DRYRUN_AFTER_ROLE_MERCHANT_STAFF "$after_role" || ok=0
  emit DRYRUN_AFTER_ROLES_COUNT "$after_count" || ok=0
  emit DRYRUN_AFTER_HAS_MERCHANT_STAFF "$after_staff" || ok=0
  emit DRYRUN_AFTER_X_OBSOLETE "$x_obsolete" || ok=0
  emit DRYRUN_PERSISTED "$persisted" || ok=0
  emit R1_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-replay-apply-idempotent.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3156 R2：apply 首次落库 + 第二次零写入（updated_at 不变、审计仍 1 条）"

  local rc
  run_go_test "APPLY" '^TestReplayMergedAccountApplyIdempotent3156$' "$WORK/r2.log"
  rc=$?

  local apply1_changed apply1_audit apply1_role apply1_roles apply1_x apply1_mm_y apply1_mm_x
  local apply2_changed apply2_audit apply2_updated
  apply1_changed="$(pick APPLY1_CHANGED "$WORK/r2.log.clean")"
  apply1_audit="$(pick APPLY1_AUDIT_ROWS "$WORK/r2.log.clean")"
  apply1_role="$(pick APPLY1_ROLE_MERCHANT_STAFF "$WORK/r2.log.clean")"
  apply1_roles="$(pick APPLY1_ROLES_COUNT "$WORK/r2.log.clean")"
  apply1_x="$(pick APPLY1_X_OBSOLETE "$WORK/r2.log.clean")"
  apply1_mm_y="$(pick APPLY1_MM_ON_Y "$WORK/r2.log.clean")"
  apply1_mm_x="$(pick APPLY1_MM_ON_X "$WORK/r2.log.clean")"
  apply2_changed="$(pick APPLY2_CHANGED "$WORK/r2.log.clean")"
  apply2_audit="$(pick APPLY2_AUDIT_ROWS "$WORK/r2.log.clean")"
  apply2_updated="$(pick APPLY2_UPDATED_AT_UNCHANGED "$WORK/r2.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check APPLY1_CHANGED 1 "$apply1_changed" || ok=0
  check APPLY1_AUDIT_ROWS 1 "$apply1_audit" || ok=0
  check APPLY1_ROLE_MERCHANT_STAFF 1 "$apply1_role" || ok=0
  check APPLY1_ROLES_COUNT 4 "$apply1_roles" || ok=0
  check APPLY1_X_OBSOLETE 1 "$apply1_x" || ok=0
  check APPLY1_MM_ON_Y 1 "$apply1_mm_y" || ok=0
  check APPLY1_MM_ON_X 0 "$apply1_mm_x" || ok=0
  check APPLY2_CHANGED 0 "$apply2_changed" || ok=0
  check APPLY2_AUDIT_ROWS 1 "$apply2_audit" || ok=0
  check APPLY2_UPDATED_AT_UNCHANGED 1 "$apply2_updated" || ok=0

  emit APPLY1_CHANGED "$apply1_changed" || ok=0
  emit APPLY1_AUDIT_ROWS "$apply1_audit" || ok=0
  emit APPLY1_ROLE_MERCHANT_STAFF "$apply1_role" || ok=0
  emit APPLY1_ROLES_COUNT "$apply1_roles" || ok=0
  emit APPLY1_X_OBSOLETE "$apply1_x" || ok=0
  emit APPLY1_MM_ON_Y "$apply1_mm_y" || ok=0
  emit APPLY1_MM_ON_X "$apply1_mm_x" || ok=0
  emit APPLY2_CHANGED "$apply2_changed" || ok=0
  emit APPLY2_AUDIT_ROWS "$apply2_audit" || ok=0
  emit APPLY2_UPDATED_AT_UNCHANGED "$apply2_updated" || ok=0
  emit R2_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-fail-closed.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3156 R3：fail-closed（空 authority / 仅 member / from==to / 空 sub / 本地行缺失）"

  local rc
  run_go_test "FAILCLOSED" '^TestReplayMergedAccountFailClosed3156$' "$WORK/r3.log"
  rc=$?

  local nogrant_x nogrant_y nogrant_skipped nogrant_role member_grant self_exit empty_exit
  nogrant_x="$(pick NOGRANT_MM_ON_X "$WORK/r3.log.clean")"
  nogrant_y="$(pick NOGRANT_MM_ON_Y "$WORK/r3.log.clean")"
  nogrant_skipped="$(pick NOGRANT_SKIPPED "$WORK/r3.log.clean")"
  nogrant_role="$(pick NOGRANT_MERCHANT_STAFF "$WORK/r3.log.clean")"
  member_grant="$(pick MEMBER_ONLY_GRANT "$WORK/r3.log.clean")"
  self_exit="$(pick SELF_REPLAY_EXIT "$WORK/r3.log.clean")"
  empty_exit="$(pick EMPTY_SUB_EXIT "$WORK/r3.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check NOGRANT_MM_ON_X 1 "$nogrant_x" || ok=0
  check NOGRANT_MM_ON_Y 0 "$nogrant_y" || ok=0
  check NOGRANT_SKIPPED 1 "$nogrant_skipped" || ok=0
  check NOGRANT_MERCHANT_STAFF 0 "$nogrant_role" || ok=0
  check MEMBER_ONLY_GRANT 0 "$member_grant" || ok=0
  check SELF_REPLAY_EXIT 1 "$self_exit" || ok=0
  check EMPTY_SUB_EXIT 1 "$empty_exit" || ok=0

  emit NOGRANT_MM_ON_X "$nogrant_x" || ok=0
  emit NOGRANT_MM_ON_Y "$nogrant_y" || ok=0
  emit NOGRANT_SKIPPED "$nogrant_skipped" || ok=0
  emit NOGRANT_MERCHANT_STAFF "$nogrant_role" || ok=0
  emit MEMBER_ONLY_GRANT "$member_grant" || ok=0
  emit SELF_REPLAY_EXIT "$self_exit" || ok=0
  emit EMPTY_SUB_EXIT "$empty_exit" || ok=0
  emit R3_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r4() {
  ARTIFACT="$OUT_DIR/R4-cli-wiring.txt"
  BODY="$WORK/r4.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3156 R4：CLI 生产入口（读 IAM 权威 / 5xx 不降级 / 零关系不迁移）+ build + 编译冒烟"

  local rc
  run_go_test "CLI" '^TestReplayMergedAccountCLI3156$' "$WORK/r4.log"
  rc=$?

  local cli_exit cli_orgs cli_changed cli_500_exit cli_500_writes cli_noauth_skipped
  cli_exit="$(pick CLI_DRYRUN_EXIT "$WORK/r4.log.clean")"
  cli_orgs="$(pick CLI_AUTHORITY_ORGS "$WORK/r4.log.clean")"
  cli_changed="$(pick CLI_DRYRUN_CHANGED "$WORK/r4.log.clean")"
  cli_500_exit="$(pick CLI_IAM500_EXIT "$WORK/r4.log.clean")"
  cli_500_writes="$(pick CLI_IAM500_WRITES "$WORK/r4.log.clean")"
  cli_noauth_skipped="$(pick CLI_NOAUTH_SKIPPED "$WORK/r4.log.clean")"

  local build_rc smoke_rc
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/r4.build.log" 2>&1
  build_rc=$?
  ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 ) > "$WORK/r4.smoke.log" 2>&1
  smoke_rc=$?

  info "go build ./... exit=$build_rc"
  tail -3 "$WORK/r4.build.log" | sed 's/^/# build: /' | tee -a "$BODY"
  info "compile smoke (go test ./... -run '^\$') exit=$smoke_rc"
  grep -cE '^ok|^\?' "$WORK/r4.smoke.log" | sed 's/^/# smoke ok-packages: /' | tee -a "$BODY"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check CLI_DRYRUN_EXIT 0 "$cli_exit" || ok=0
  check CLI_AUTHORITY_ORGS 3 "$cli_orgs" || ok=0
  check CLI_DRYRUN_CHANGED 1 "$cli_changed" || ok=0
  check CLI_IAM500_EXIT 1 "$cli_500_exit" || ok=0
  check CLI_IAM500_WRITES 0 "$cli_500_writes" || ok=0
  check CLI_NOAUTH_SKIPPED 1 "$cli_noauth_skipped" || ok=0
  check BUILD_EXIT 0 "$build_rc" || ok=0
  check COMPILE_SMOKE_EXIT 0 "$smoke_rc" || ok=0

  emit CLI_DRYRUN_EXIT "$cli_exit" || ok=0
  emit CLI_AUTHORITY_ORGS "$cli_orgs" || ok=0
  emit CLI_DRYRUN_CHANGED "$cli_changed" || ok=0
  emit CLI_IAM500_EXIT "$cli_500_exit" || ok=0
  emit CLI_IAM500_WRITES "$cli_500_writes" || ok=0
  emit CLI_NOAUTH_SKIPPED "$cli_noauth_skipped" || ok=0
  emit BUILD_EXIT "$build_rc" || ok=0
  emit COMPILE_SMOKE_EXIT "$smoke_rc" || ok=0
  emit R4_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-docs.txt"
  BODY="$WORK/r5.body"
  : > "$BODY"
  case_common_headers "#3156 R5：运维手册（台账只读 SQL / 固定顺序 / 禁写红线 / replay 命令）"

  local doc="docs/ops/user-cache-reconcile.md"
  local ledger=0 order=0 write_ban=0 replay_cmd=0

  if grep -Fq "action = 'ACCOUNT_MERGE'" "$doc" \
     && grep -Fq "from_iam_sub" "$doc" \
     && grep -Fq "to_iam_sub" "$doc" \
     && grep -Fq "audit_logs" "$doc"; then
    ledger=1
  fi

  # 顺序：beaconiam 的 apply 必须**先于** tuneloop 的 replay apply（同一份手册里）。
  local beacon_line replay_line
  beacon_line="$(grep -n 'beaconiam#529 dry-run' "$doc" | head -1 | cut -d: -f1)"
  replay_line="$(grep -n 'tuneloop replay apply' "$doc" | head -1 | cut -d: -f1)"
  if [ -n "$beacon_line" ] && [ -n "$replay_line" ] && [ "$beacon_line" -lt "$replay_line" ]; then
    order=1
  fi

  if grep -Fq '禁止手改生产 DB' "$doc" && grep -Fq '禁止 tuneloop 直连 IAM DB 写入' "$doc"; then
    write_ban=1
  fi

  if grep -Fq -- '--replay-account-merge' "$doc" \
     && grep -Fq -- '--from-iam-sub' "$doc" \
     && grep -Fq -- '--to-iam-sub' "$doc"; then
    replay_cmd=1
  fi

  local ok=1
  check DOC_LEDGER_SQL 1 "$ledger" || ok=0
  check DOC_ORDER_BEACONIAM_FIRST 1 "$order" || ok=0
  check DOC_PROD_WRITE_BAN 1 "$write_ban" || ok=0
  check DOC_REPLAY_CMD 1 "$replay_cmd" || ok=0

  emit DOC_LEDGER_SQL "$ledger" || ok=0
  emit DOC_ORDER_BEACONIAM_FIRST "$order" || ok=0
  emit DOC_PROD_WRITE_BAN "$write_ban" || ok=0
  emit DOC_REPLAY_CMD "$replay_cmd" || ok=0
  emit R5_OK "$ok" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

# --- 逐行执行 -----------------------------------------------------------------
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
  "row_$row"
  if [ -z "$ARTIFACT" ]; then
    echo "ERROR: row $row produced no artifact" >&2
    exit 2
  fi

  if [ "$MODE_FAIL" = "1" ]; then
    {
      cat "$PROVENANCE"
      cat "$BODY"
      printf 'RESULT: FAIL\n'
    } > "$ARTIFACT"
    echo "ERROR: $row 的机器断言未通过（见上方 MISMATCH 行）" >&2
    printf 'ARTIFACT:%s\n' "$ARTIFACT"
    exit 1
  fi

  {
    cat "$PROVENANCE"
    cat "$BODY"
  } > "$ARTIFACT"

  FINISH_OUT="$(verify_lib_finish "$ISSUE" 2>&1)"
  FINISH_RC=$?

  RESULT_LINE="$(printf '%s\n' "$FINISH_OUT" | grep -E '^RESULT: (PASS|FAIL)$' | tail -1)"
  [ -n "$RESULT_LINE" ] || RESULT_LINE="RESULT: FAIL"
  printf '%s\n' "$RESULT_LINE" >> "$ARTIFACT"
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$ARTIFACT"
  [ "$FINISH_RC" = "0" ] || exit "$FINISH_RC"
done

exit 0
