#!/usr/bin/env bash
# #3254 证据/回归测试：cron 兜底路径的 env **导出**（运行器自行 `set -a` 加载 reconcile.env）
# 与「env 先于默认日期求值」。
#
# 全离线：fake gh（记录调用）、fake 对账子进程（镜像 env 闸门 + 写 probe）、沙箱 HOME +
# XDG_STATE_HOME、fake date（仅 r4）。绝不发真实 Issue、绝不读真实库、绝不写仓库外状态。
#
# 用法：
#   bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r1   # env 文件 → 导出 → 子进程（dry-run + 实跑）
#   bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r2   # 红态对照：修复前版本必须失败且无 probe
#   bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r3   # 五个负例（缺文件/缺字段/子进程失败/空日期/env DRY_RUN）
#   bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r4   # env 先于默认日期求值（TZ 同源）
#   bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r5   # 调度契约（unit / cron 行）不变
#   bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r6   # 文档口径（自行加载导出 / 无手工 set -a）
#   bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r7   # 既有 #2625/#2631 harness 无回归
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO" || exit 2

ISSUE=3254
RUNNER="scripts/reconcile-user-cache-cron.sh"
DOC="docs/ops/user-cache-reconcile.md"
HARNESS_2625="scripts/tests/test_reconcile_user_cache_cron_2625.sh"
HARNESS_2631="scripts/tests/test_reconcile_user_cache_cron_2631.sh"
PREFIX_REF="${PREFIX_REF:-origin/develop}"
ROW="${1:-}"

# ---------------------------------------------------------------- provenance
HEAD_SHA="$(git rev-parse HEAD)"
FIX_REF="${FIX_COMMIT:-$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)}"
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}" 2>/dev/null || git rev-parse HEAD)"
if ! git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null; then
  echo "FATAL: FIX_COMMIT is not an ancestor of HEAD" >&2
  exit 3
fi
FIX_SHORT="$(git rev-parse --short=8 "$FIX_SHA")"
DIRTY=false
if [ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp')" ]; then
  DIRTY=true
fi
echo "# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
echo "GENERATED_AT_HEAD=$HEAD_SHA"

# ------------------------------------------------------------------- helpers
TMP="$(mktemp -d "${TMPDIR:-$REPO/tmp}/reconcile-cron-$ISSUE.XXXXXX")" || exit 2
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

FAILED=0
expect() { # name expected actual
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    printf '%s=%s\n' "$name" "$actual"
  else
    printf '%s=MISMATCH(expected=%s actual=%s)\n' "$name" "$expected" "$actual"
    FAILED=1
  fi
}
tok() { # file name
  grep -E "^$2=" "$1" 2>/dev/null | head -n 1 | cut -d= -f2-
}
finish() {
  if [ "$FAILED" = "0" ]; then
    echo "TEST_EXIT=0"
    echo "RESULT: PASS"
    exit 0
  fi
  echo "TEST_EXIT=1"
  echo "RESULT: FAIL"
  exit 1
}

mkdir -p "$TMP/fakebin" "$TMP/home" "$TMP/state"
SANDBOX_HOME="$TMP/home"
SANDBOX_STATE="$TMP/state"
GH_LOG="$TMP/gh.log"
ENV_DIR="$SANDBOX_HOME/.config/tuneloop"
ENV_FILE="$ENV_DIR/reconcile.env"
ARCHIVE_DIR="$SANDBOX_STATE/tuneloop/reconcile"
mkdir -p "$ENV_DIR"
: > "$GH_LOG"

# fake gh：记录每次调用；list 返回 FAKE_GH_LIST_JSON；create 返回固定单号。
cat > "$TMP/fakebin/gh" <<'FAKEGH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${GH_LOG:-/dev/null}"
cmd="${1:-}"; sub="${2:-}"
case "$cmd $sub" in
  "issue list")
    printf '%s\n' "${FAKE_GH_LIST_JSON:-[]}"
    exit 0
    ;;
  "issue create")
    if [ "${FAKE_GH_CREATE_RC:-0}" != "0" ]; then
      echo "HTTP 401: Bad credentials (fake)" >&2
      exit "${FAKE_GH_CREATE_RC}"
    fi
    printf 'https://github.com/fake/repo/issues/%s\n' "${FAKE_GH_CREATE_NUMBER:-777}"
    exit 0
    ;;
  "issue comment")
    exit "${FAKE_GH_COMMENT_RC:-0}"
    ;;
esac
exit 0
FAKEGH
chmod +x "$TMP/fakebin/gh"

# fake 对账子进程：镜像真子脚本的 env 闸门（缺库名 → RESULT: FAIL + exit 2），
# 成功时把收到的环境写入 RECONCILE_ENV_PROBE —— 既证「成功」，又证「值确实到达子进程」。
cat > "$TMP/fake-reconcile.sh" <<'FAKERECON'
#!/usr/bin/env bash
name="${BEACONIAM_DB_NAME:-${BEACONIAM_DB:-}}"
tname="${TUNELOOP_DB_NAME:-${TUNELOOP_DB:-}}"
if [ -z "$name" ]; then
  echo "RESULT: FAIL (missing env BEACONIAM_DB_NAME)" >&2
  echo "RESULT: FAIL (missing env BEACONIAM_DB_NAME)"
  exit 2
fi
if [ -z "$tname" ]; then
  echo "RESULT: FAIL (missing env TUNELOOP_DB_NAME)" >&2
  echo "RESULT: FAIL (missing env TUNELOOP_DB_NAME)"
  exit 2
fi
if [ "${FAKE_RECONCILE_MODE:-zero}" = "fail" ]; then
  echo "RESULT: FAIL (fake unreachable db)" >&2
  echo "RESULT: FAIL (fake unreachable db)"
  exit 2
fi
if [ -n "${RECONCILE_ENV_PROBE:-}" ]; then
  {
    printf 'BEACONIAM_DB_NAME=%s\n' "$name"
    printf 'BEACONIAM_DB_PASSWORD=%s\n' "${BEACONIAM_DB_PASSWORD:-}"
    printf 'TUNELOOP_DB_NAME=%s\n' "$tname"
    printf 'TZ=%s\n' "${TZ:-}"
  } > "$RECONCILE_ENV_PROBE"
fi
zero_tokens='{"RECONCILE_DATE":"fixture","RECONCILE_SOURCE":"fixture","USERS_LOCAL":"10","USERS_IAM_ACTIVE":"10","TENANT_MISMATCH":"0","ORG_MISMATCH":"0","NIL_UUID":"0","MISSING_LOCAL":"0","ORPHAN_LOCAL":"0","ROLE_MISMATCH":"0","ROLE_UNVERIFIED":"0","CONTEXT_AMBIGUOUS":"0","MEMBER_ONLY":"0","IAM_MISSING":"0","ORG_UNRESOLVED":"0","ROLE_REPAIR_SUPPORTED":"0","DB_WRITES":"0"}'
jq -n --argjson t "$zero_tokens" '{tokens:$t, rows:[]}'
FAKERECON
chmod +x "$TMP/fake-reconcile.sh"

# fake date（仅 r4）：`+%F` 时按 TZ 输出确定性日期，其余一律代理真 date。
REAL_DATE="$(command -v date)"
mkdir -p "$TMP/fakebin-date"
cat > "$TMP/fakebin-date/date" <<FAKEDATE
#!/usr/bin/env bash
for a in "\$@"; do
  case "\$a" in
    -d|--date) exec "$REAL_DATE" "\$@" ;;
  esac
done
for a in "\$@"; do
  if [ "\$a" = "+%F" ]; then
    if [ "\${TZ:-}" = "UTC" ]; then echo 2030-01-01; else echo 2030-01-09; fi
    exit 0
  fi
done
exec "$REAL_DATE" "\$@"
FAKEDATE
chmod +x "$TMP/fakebin-date/date"

write_env_full() { # [extra line...]
  {
    echo 'BEACONIAM_DB_NAME=env_beaconiam'
    echo 'TUNELOOP_DB_NAME=env_tuneloop'
    echo 'BEACONIAM_DB_PASSWORD=env_pw'
    echo 'TUNELOOP_DB_PASSWORD=env_tw'
    echo 'TZ=UTC'
    local extra
    for extra in "$@"; do printf '%s\n' "$extra"; done
  } > "$ENV_FILE"
}

# 运行被测运行器：清空继承的库名/TZ（保证「未预导出」是真实条件），
# 父进程只留 BEACONIAM_DB_PASSWORD 用于证明「env 文件值覆盖继承值」。
RUNNER_UNDER_TEST="$REPO/$RUNNER"
run_runner() { # outfile args...
  local out="$1"; shift
  env -u BEACONIAM_DB_NAME -u TUNELOOP_DB_NAME -u TZ \
    HOME="$SANDBOX_HOME" \
    XDG_STATE_HOME="$SANDBOX_STATE" \
    PATH="${RUN_PATH:-$TMP/fakebin:$PATH}" \
    GH_LOG="$GH_LOG" \
    RECONCILE_ENV_PROBE="${RUN_PROBE:-}" \
    BEACONIAM_DB_PASSWORD="${RUN_PARENT_PASSWORD:-}" \
    FAKE_RECONCILE_MODE="${FAKE_RECONCILE_MODE:-zero}" \
    FAKE_GH_LIST_JSON="${FAKE_GH_LIST_JSON:-[]}" \
    FAKE_GH_CREATE_NUMBER="${FAKE_GH_CREATE_NUMBER:-777}" \
    FAKE_GH_CREATE_RC="${FAKE_GH_CREATE_RC:-0}" \
    FAKE_GH_COMMENT_RC="${FAKE_GH_COMMENT_RC:-0}" \
    GH_BIN="$TMP/fakebin/gh" \
    RECONCILE_BIN="$TMP/fake-reconcile.sh" \
    bash "$RUNNER_UNDER_TEST" "$@" > "$out" 2>&1
  printf '%s' "$?"
}

case "$ROW" in
r1)
  write_env_full
  : > "$GH_LOG"

  # 1) dry-run：完整 env 文件 + 父进程未导出库名 → 必须 PASS 且零写入零 gh 调用。
  RUN_PROBE="$TMP/r1-dry.probe"; rm -f "$RUN_PROBE"
  RUN_PARENT_PASSWORD="parent_pw"
  D_OUT="$TMP/r1-dry.txt"
  D_RC="$(run_runner "$D_OUT" --dry-run)"
  sed 's/^/  /' "$D_OUT"
  expect R1_DRYRUN_EXIT 0 "$D_RC"
  expect R1_DRYRUN_RESULT_PASS 1 "$(grep -c '^RESULT: PASS' "$D_OUT")"
  expect R1_DRYRUN_GH_CALLS 0 "$(tok "$D_OUT" GH_CALLS)"
  expect R1_DRYRUN_FILES_WRITTEN 0 "$(tok "$D_OUT" FILES_WRITTEN)"

  # 2) 实跑：同一场景（零差异）必须 PASS，并且子进程真的收到了 env 文件里的值。
  RUN_PROBE="$TMP/r1-real.probe"; rm -f "$RUN_PROBE"
  R_OUT="$TMP/r1-real.txt"
  R_RC="$(run_runner "$R_OUT")"
  sed 's/^/  /' "$R_OUT"
  expect R1_EXIT 0 "$R_RC"
  expect R1_REAL_RESULT_PASS 1 "$(grep -c '^RESULT: PASS' "$R_OUT")"
  expect R1_REAL_GH_CALLS 0 "$(tok "$R_OUT" GH_CALLS)"
  expect R1_CHILD_SAW_NAME 1 "$([ "$(tok "$RUN_PROBE" BEACONIAM_DB_NAME)" = "env_beaconiam" ] && echo 1 || echo 0)"
  expect R1_CHILD_SAW_PASSWORD 1 "$([ -n "$(tok "$RUN_PROBE" BEACONIAM_DB_PASSWORD)" ] && echo 1 || echo 0)"
  # 优先级（D-4）：env 文件值覆盖父进程继承值（env_pw 胜 parent_pw）。
  expect R1_CHILD_PRECEDENCE_FILE 1 "$([ "$(tok "$RUN_PROBE" BEACONIAM_DB_PASSWORD)" = "env_pw" ] && echo 1 || echo 0)"
  finish
  ;;

r2)
  # 红态对照：#3254 修复前的运行器（BASE_REF = origin/develop）在同一场景必须失败，
  # 且子进程 probe 不存在（证明诊断指向 env 未导出，而不是缺字段）。
  mkdir -p "$TMP/prefix"
  if ! git show "$PREFIX_REF:$RUNNER" > "$TMP/prefix/reconcile-user-cache-cron.sh" 2>/dev/null; then
    echo "FATAL: cannot read $PREFIX_REF:$RUNNER" >&2
    echo "RESULT: FAIL"
    exit 1
  fi
  RUNNER_UNDER_TEST="$TMP/prefix/reconcile-user-cache-cron.sh"
  write_env_full
  : > "$GH_LOG"
  RUN_PROBE="$TMP/r2.probe"; rm -f "$RUN_PROBE"
  P_OUT="$TMP/r2-prefix.txt"
  P_RC="$(run_runner "$P_OUT" --dry-run)"
  sed 's/^/  /' "$P_OUT"
  expect R2_PREFIX_NO_MISSING_ENV 1 "$([ "$(grep -c '^MISSING_ENV=' "$P_OUT")" = "0" ] && echo 1 || echo 0)"
  expect R2_PREFIX_EXIT 2 "$P_RC"
  expect R2_PREFIX_RESULT_FAIL 1 "$(grep -c '^RESULT: FAIL' "$P_OUT")"
  expect R2_PREFIX_CHILD_PROBE_ABSENT 1 "$([ -f "$RUN_PROBE" ] && echo 0 || echo 1)"
  finish
  ;;

r3)
  mkdir -p "$ARCHIVE_DIR"

  # (1) 无 env 文件 + 父进程未导出 → 仍必须 MISSING_ENV=<name> + exit 2（不得因修复放行）。
  rm -f "$ENV_FILE"
  : > "$GH_LOG"
  N_OUT="$TMP/r3-no-envfile.txt"
  N_RC="$(run_runner "$N_OUT" --dry-run --date 2030-02-01)"
  sed 's/^/  /' "$N_OUT"
  expect R3_NO_ENVFILE_EXIT 2 "$N_RC"
  expect R3_NO_ENVFILE_MISSING_IS_NAME 1 "$([ "$(tok "$N_OUT" MISSING_ENV)" = "BEACONIAM_DB_NAME" ] && echo 1 || echo 0)"

  # (2) env 文件只有 IAM 库名 → 缺 TUNELOOP_DB_NAME 仍必须显式失败。
  printf 'BEACONIAM_DB_NAME=env_beaconiam\n' > "$ENV_FILE"
  PA_OUT="$TMP/r3-partial.txt"
  PA_RC="$(run_runner "$PA_OUT" --dry-run --date 2030-02-02)"
  sed 's/^/  /' "$PA_OUT"
  expect R3_PARTIAL_EXIT 2 "$PA_RC"
  expect R3_PARTIAL_MISSING_IS_NAME 1 "$([ "$(tok "$PA_OUT" MISSING_ENV)" = "TUNELOOP_DB_NAME" ] && echo 1 || echo 0)"

  # (3) 完整 env + 子进程失败（模拟库不可达）→ 建失败单 + RESULT: FAIL + exit 2（不吞错）。
  write_env_full
  : > "$GH_LOG"
  F_OUT="$TMP/r3-child-fail.txt"
  F_RC="$(FAKE_RECONCILE_MODE=fail FAKE_GH_CREATE_NUMBER=777 run_runner "$F_OUT" --date 2030-02-03)"
  sed 's/^/  /' "$F_OUT"
  expect R3_CHILD_FAIL_EXIT 2 "$F_RC"
  expect R3_CHILD_FAIL_RESULT_FAIL 1 "$(grep -c '^RESULT: FAIL' "$F_OUT")"
  expect R3_CHILD_FAIL_ISSUE 777 "$(tok "$F_OUT" FAILURE_ISSUE)"

  # (4) --date "" → MISSING_ENV=date + exit 2（禁止静默回退今天）。
  E_OUT="$TMP/r3-empty-date.txt"
  E_RC="$(run_runner "$E_OUT" --date "" --dry-run)"
  sed 's/^/  /' "$E_OUT"
  expect R3_EMPTY_DATE_EXIT 2 "$E_RC"
  expect R3_EMPTY_DATE_MISSING_IS_DATE 1 "$([ "$(tok "$E_OUT" MISSING_ENV)" = "date" ] && echo 1 || echo 0)"

  # (5) env 文件误置 DRY_RUN=1 → 仍必须实跑（控制变量只由命令行决定），并落归档。
  write_env_full 'DRY_RUN=1'
  : > "$GH_LOG"
  V_OUT="$TMP/r3-env-dryrun.txt"
  V_RC="$(run_runner "$V_OUT" --date 2030-02-05)"
  sed 's/^/  /' "$V_OUT"
  V_ARCHIVE="$(tok "$V_OUT" ARCHIVE)"
  expect R3_ENV_DRYRUN_EXIT 0 "$V_RC"
  expect R3_ENV_DRYRUN_IGNORED 1 "$([ "$(tok "$V_OUT" DRY_RUN)" = "0" ] && [ -f "$V_ARCHIVE" ] && echo 1 || echo 0)"
  finish
  ;;

r4)
  # D3：env 文件里的 TZ 必须同时作用于运行器日期与子进程 token 日期。
  write_env_full
  : > "$GH_LOG"
  RUN_PATH="$TMP/fakebin-date:$TMP/fakebin:$PATH"
  RUN_PROBE="$TMP/r4.probe"; rm -f "$RUN_PROBE"
  T_OUT="$TMP/r4-date.txt"
  T_RC="$(run_runner "$T_OUT" --dry-run)"
  sed 's/^/  /' "$T_OUT"
  expect R4_EXIT 0 "$T_RC"
  expect R4_DATE_FROM_ENV_TZ 1 "$(grep -c '^RECONCILE_DATE=2030-01-01$' "$T_OUT")"
  expect R4_CHILD_TZ_UTC 1 "$([ "$(tok "$RUN_PROBE" TZ)" = "UTC" ] && echo 1 || echo 0)"
  expect R4_RESULT_PASS 1 "$(grep -c '^RESULT: PASS' "$T_OUT")"
  finish
  ;;

r5)
  # 调度契约不变：unit 仍只写 EnvironmentFile（零密钥），cron 行仍无内联 env / set -a。
  S_OUT="$TMP/r5-systemd.txt"
  HOME="$SANDBOX_HOME" XDG_STATE_HOME="$SANDBOX_STATE" \
    bash scripts/install-user-cache-reconcile-timer.sh --print --backend systemd > "$S_OUT" 2>&1
  C_OUT="$TMP/r5-cron.txt"
  HOME="$SANDBOX_HOME" XDG_STATE_HOME="$SANDBOX_STATE" \
    bash scripts/install-user-cache-reconcile-timer.sh --print --backend cron > "$C_OUT" 2>&1
  expect R5_UNIT_ENVFILE 1 "$(grep -c '^EnvironmentFile=%h/.config/tuneloop/reconcile.env$' "$S_OUT")"
  expect R5_UNIT_SECRET_LINES 0 "$(grep -Eic 'PASSWORD|SECRET|TOKEN' "$S_OUT")"
  expect R5_CRON_NO_INLINE_ENV 1 "$(grep -Eq 'set -a|BEACONIAM_DB|TUNELOOP_DB' "$C_OUT" && echo 0 || echo 1)"
  expect R5_CRON_MARKER 1 "$(grep -Fxc '# opencode-user-cache-reconcile' "$C_OUT")"
  expect R5_EXECSTART_NO_APPLY 1 "$([ "$(grep '^ExecStart=' "$S_OUT" | grep -c -- '--apply')" = "0" ] && echo 1 || echo 0)"
  finish
  ;;

r6)
  # 文档口径：运行器自行加载并导出；手工复跑不再要求 set -a；unit/TZ 口径仍在。
  # 出现次数 ≥1 即算命中（文档多处引用同一口径，不把重复叙述判成缺陷）。
  expect R6_DOC_SELF_LOAD 1 "$([ "$(grep -c '运行器自行加载并导出' "$DOC")" -ge 1 ] && echo 1 || echo 0)"
  expect R6_DOC_NO_MANUAL_EXPORT 0 "$(grep -Ec '必须.*set -a|set -a.*必须' "$DOC")"
  expect R6_DOC_UNIT_ENVFILE 1 "$(grep -Fc 'EnvironmentFile=%h/.config/tuneloop/reconcile.env' "$DOC")"
  expect R6_DOC_TZ_ORDER 1 "$(grep -c '作用于运行器日期与子进程 token 日期' "$DOC")"
  finish
  ;;

r7)
  # 无回归：#2625/#2631 夹具逐字未改，复跑其 env 传递路径。
  R2625_OUT="$TMP/r7-2625-r2.txt"
  bash "$HARNESS_2625" r2 > "$R2625_OUT" 2>&1
  RC_2625=$?
  sed 's/^/  /' "$R2625_OUT" | tail -n 12
  expect R7_2625_R2_EXIT 0 "$RC_2625"
  expect R7_2625_R2_PASS 1 "$([ "$(grep -c '^RESULT: PASS' "$R2625_OUT")" -ge 1 ] && echo 1 || echo 0)"

  R2631_OUT="$TMP/r7-2631-h1.txt"
  bash "$HARNESS_2631" h1 > "$R2631_OUT" 2>&1
  RC_2631=$?
  sed 's/^/  /' "$R2631_OUT" | tail -n 12
  expect R7_2631_H1_EXIT 0 "$RC_2631"
  expect R7_2631_H1_ESCALATED 1 "$(grep -c '^H1_RUN1_ESCALATED=1$' "$R2631_OUT")"
  finish
  ;;

*)
  echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7>" >&2
  exit 2
  ;;
esac
