#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3214.sh — evidence runner for #3214
#   凭据尝试频控（账号 + IP 失败计数 / 冷却 / 锁定）覆盖账密登录与注销二次确认
#
# 用法：bash scripts/verify-3214.sh <r1|r2|r3|r4|r5|r6|r7|r8>
#   r1  docs/evidence/3214/R1-cancel-account-throttle.txt
#       注销端点账号维度：前 3 次错密码 409/40923，第 4 次 429/42900
#       （dimension=account，Retry-After 头 + retry_after_seconds），且第 4 次
#       **不**调 IAM（VerifyPassword 计数不增）、IAM 写 0 次、本地零写入、审计 0 行。
#   r2  docs/evidence/3214/R2-cancel-cooldown-reset.txt
#       冷却到期自动恢复（正确密码 200/20000，账号未被永久锁死）+ 成功清零后仍允许
#       3 次失败（第 4 次才再次 429）。
#   r3  docs/evidence/3214/R3-ip-dimension.txt
#       IP 维度：同一 IP 用 2 个不同账号各错 1 次后，第 3 个账号 429 且
#       dimension=ip，IAM 只被调用 2 次；账号桶未被误锁（换 IP 后仍 40923）。
#   r4  docs/evidence/3214/R4-login-throttle.txt
#       POST /api/auth/login 同口径：3 次 401/40006，第 4 次 429/42900 且 IAM token
#       端点命中次数保持 3；冷却后正确密码 200/20000。
#   r5  docs/evidence/3214/R5-config-defaults.txt
#       配置项默认值 5/900/30/300/900/20000、非法值回落默认（含告警）、
#       AUTH_THROTTLE_DISABLED=true 时 check 恒放行。
#   r6  docs/evidence/3214/R6-memory-and-keys.txt
#       内存上界（MaxEntries=3 时插 5 键仍为 3）、过期清理、键归一化（大小写/空白
#       变体共享同一账号桶，空白标识不与空标识撞键）。
#   r7  docs/evidence/3214/R7-docs-and-env.txt
#       api.md 429/42900 行 + 新小节配置项 + .env.example 七个键（静态核验）。
#   r8  docs/evidence/3214/R8-existing-regression.txt
#       既有 #3168 注销用例 + 登录既有用例（不达阈值 → 40923/40002 不变）+
#       go build ./... + go test ./... -run '^$' 编译冒烟。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact（其余行未落盘时对账必然 FAIL，属预期）。
#   * 整数 token 经 verify_lib_emit；字符串取值 token（R3_BLOCKED_DIMENSION=ip）
#     由 text_from 原样写入——verify_lib_emit 只接受整数取值。
#   * 重命令（go test / go build）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例与 `-run '^$'` 编译冒烟。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），脚本不写死主机名；数据库不可达时
#   `go test` 直接非 0（禁 skip），不静默判绿。
#
# 产物生成顺序：`verify_lib_finish` 对账**全部**合同行，兄弟产物未落盘时本行末行
#   必然 `RESULT: FAIL`（预期）。推荐 r1 → … → r8 跑一轮后再跑一轮（幂等）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3214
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
FIX_COMMIT_PIN="c87f0440606aec04297209a106bb93e7a6f5cf22"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3168/#3061 同口径的 15433 实例），绝不连开发库。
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
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY="$WORK/body.txt"
: > "$BODY"

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**改动。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

provenance_line() {
  local sha short
  sha="$(git rev-parse "${FIX_REF}^{commit}" 2>/dev/null)" || return 2
  if [ "$FIX_REF" != "HEAD" ] && ! git merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
    echo "ERROR: FIX_REF=$FIX_REF is not an ancestor of HEAD (stale artifact reference)" >&2
    return 2
  fi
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3214 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3214 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

MODE_FAIL=0

run_go_test() { # <label> <package> <run-regex> <logfile>
  local label="$1" pkg="$2" selector="$3" log="$4"
  (
    cd "$REPO/backend" || exit 2
    heavy go test "$pkg" -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -12
  return $rc
}

# compile_smoke — 编译冒烟：跑到每个包但不执行任何用例（`-run '^$'`）。
# 日志行必须同时含 `go test` 与 `-run`，否则 P20 会把它当作本地全量套件痕迹。
compile_smoke() {
  local log="$1" build_log="$2" rc=0
  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$build_log" 2>&1 || rc=1
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./... -run '^$' -count=1
  ) > "$log" 2>&1 || rc=1
  if [ "$rc" -eq 0 ]; then
    info "compile smoke: go build ./... + go test ./... -run ^\$ (cwd=backend) rc=0"
  else
    info "compile smoke: go build ./... + go test ./... -run ^\$ (cwd=backend) rc=$rc"
    tail -n 20 "$build_log" "$log" | sed 's/^/# /' | tee -a "$BODY"
  fi
  return "$rc"
}

# text_from <prefix> <logfile> <TOKEN> <LOGNAME>
# 写入字符串取值 token（如 `R3_BLOCKED_DIMENSION=ip`）：值取自用例原样打印的
# `#3214 <LOGNAME>=<value>`，不做整数格式校验（verify_lib_emit 只接受整数）。
text_from() {
  local prefix="$1" log="$2" token="$3" name="$4" value
  value="$(grep -oE "#3214 ${name}=[A-Za-z0-9_.:-]+" "$log" 2>/dev/null | tail -n 1 | cut -d= -f2-)"
  case "$value" in
    ""|*" ") value="MISSING" ;;
  esac
  printf '%s_%s=%s\n' "$prefix" "$token" "$value" | tee -a "$BODY"
}

# tokens_from <prefix> <logfile> <NAME> [<NAME> ...]
tokens_from() {
  local prefix="$1" log="$2"
  shift 2
  local name value
  for name in "$@"; do
    value="$(pick "$name" "$log")"
    emit "${prefix}_${name}" "$value"
  done
}

# finish_artifact <artifact-path>
finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  {
    cat "$PROVENANCE"
    cat "$BODY"
    printf '%s\n' "$result_line"
  } > "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 20
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") exit 0 ;;
    *) exit 1 ;;
  esac
}

case "$MODE" in
  r1)
    ARTIFACT="$OUT_DIR/R1-cancel-account-throttle.txt"
    test_db_env
    run_go_test "R1" ./handlers '^TestAuthThrottleCancelAccountDimension3214$' "$WORK/r1.log" || MODE_FAIL=1
    tokens_from R1 "$WORK/r1.log" ATTEMPT_HTTP ATTEMPT_CODE FAILURES_ALLOWED VERIFY_CALLS \
      THROTTLE_HTTP THROTTLE_CODE RETRY_AFTER_SECONDS RETRY_AFTER_HEADER \
      NO_EXTRA_VERIFY_CALL IAM_WRITES LOCAL_UNCHANGED AUDIT_ROWS OK
    text_from R1 "$WORK/r1.log" THROTTLE_DIMENSION THROTTLE_DIMENSION
    text_from R1 "$WORK/r1.log" THROTTLE_REASON THROTTLE_REASON
    finish_artifact "$ARTIFACT"
    ;;
  r2)
    ARTIFACT="$OUT_DIR/R2-cancel-cooldown-reset.txt"
    test_db_env
    run_go_test "R2" ./handlers '^TestAuthThrottleCancelCooldownAndReset3214$' "$WORK/r2.log" || MODE_FAIL=1
    tokens_from R2 "$WORK/r2.log" THROTTLED_HTTP THROTTLED_CODE AFTER_COOLDOWN_HTTP \
      AFTER_COOLDOWN_CODE FAILURES_AFTER_RESET FOURTH_AFTER_RESET_HTTP \
      FOURTH_AFTER_RESET_CODE RESET_ALLOWS_3 OK
    finish_artifact "$ARTIFACT"
    ;;
  r3)
    ARTIFACT="$OUT_DIR/R3-ip-dimension.txt"
    test_db_env
    run_go_test "R3" ./handlers '^TestAuthThrottleIPDimension3214$' "$WORK/r3.log" || MODE_FAIL=1
    tokens_from R3 "$WORK/r3.log" BLOCKED_HTTP BLOCKED_CODE VERIFY_CALLS ACCOUNT_BUCKET_CLEAR OK
    text_from R3 "$WORK/r3.log" BLOCKED_DIMENSION BLOCKED_DIMENSION
    finish_artifact "$ARTIFACT"
    ;;
  r4)
    ARTIFACT="$OUT_DIR/R4-login-throttle.txt"
    test_db_env
    run_go_test "R4" ./handlers '^TestAuthThrottleLoginEndpoint3214$' "$WORK/r4.log" || MODE_FAIL=1
    tokens_from R4 "$WORK/r4.log" WRONG_HTTP WRONG_CODE FAILURES_ALLOWED IAM_TOKEN_CALLS \
      THROTTLE_HTTP THROTTLE_CODE TOKEN_CALLS_AFTER_BLOCK AFTER_COOLDOWN_HTTP AFTER_COOLDOWN_CODE OK
    finish_artifact "$ARTIFACT"
    ;;
  r5)
    ARTIFACT="$OUT_DIR/R5-config-defaults.txt"
    test_db_env
    run_go_test "R5" ./handlers '^TestAuthThrottleConfigDefaults3214$' "$WORK/r5.log" || MODE_FAIL=1
    tokens_from R5 "$WORK/r5.log" DEFAULT_ACCOUNT_MAX DEFAULT_ACCOUNT_COOLDOWN DEFAULT_IP_MAX \
      DEFAULT_IP_COOLDOWN DEFAULT_WINDOW DEFAULT_MAX_ENTRIES INVALID_FALLBACK DISABLED_ALLOWS OK
    finish_artifact "$ARTIFACT"
    ;;
  r6)
    ARTIFACT="$OUT_DIR/R6-memory-and-keys.txt"
    test_db_env
    run_go_test "R6" ./handlers '^TestAuthThrottleMemoryBoundAndKeyNormalization3214$' "$WORK/r6.log" || MODE_FAIL=1
    tokens_from R6 "$WORK/r6.log" MAX_ENTRIES LEN_AFTER_FIVE LEN_AFTER_EXPIRY \
      EXPIRED_PURGED KEY_NORMALIZED EMPTY_KEY_DISTINCT OK
    finish_artifact "$ARTIFACT"
    ;;
  r7)
    ARTIFACT="$OUT_DIR/R7-docs-and-env.txt"
    doc_429=0
    if grep -qF '42900' docs/spec/api/api.md; then doc_429=1; fi
    emit R7_API_DOC_429 "$doc_429"

    doc_config=0
    if grep -qF 'too_many_attempts' docs/spec/api/api.md \
      && grep -qF 'AUTH_THROTTLE_ACCOUNT_MAX' docs/spec/api/api.md \
      && grep -qF 'AUTH_THROTTLE_ACCOUNT_COOLDOWN_SECONDS' docs/spec/api/api.md \
      && grep -qF 'AUTH_THROTTLE_IP_MAX' docs/spec/api/api.md \
      && grep -qF 'AUTH_THROTTLE_IP_COOLDOWN_SECONDS' docs/spec/api/api.md \
      && grep -qF 'AUTH_THROTTLE_WINDOW_SECONDS' docs/spec/api/api.md \
      && grep -qF 'AUTH_THROTTLE_MAX_ENTRIES' docs/spec/api/api.md \
      && grep -qF 'AUTH_THROTTLE_DISABLED' docs/spec/api/api.md; then doc_config=1; fi
    emit R7_API_DOC_CONFIG "$doc_config"

    # §2.4.2 错误码表必须新增 429 行（与 40923 区分）。
    # 先落文件再 grep：`set -o pipefail` 下 producer 被 grep 早退 SIGPIPE 会让
    # 管道状态非 0，逐行判定会假阴性。
    awk '/#### 2\.4\.2 /{in_s=1} in_s && /^#### 2\.4\.3 /{in_s=0} in_s' docs/spec/api/api.md \
      > "$WORK/api-242.txt" 2>/dev/null || true
    doc_cancel_429=0
    if grep -qE '^\|.*\| 429 \|.*42900' "$WORK/api-242.txt"; then doc_cancel_429=1; fi
    emit R7_API_DOC_CANCEL_429 "$doc_cancel_429"

    env_example=1
    for key in AUTH_THROTTLE_ACCOUNT_MAX AUTH_THROTTLE_ACCOUNT_COOLDOWN_SECONDS \
      AUTH_THROTTLE_IP_MAX AUTH_THROTTLE_IP_COOLDOWN_SECONDS AUTH_THROTTLE_WINDOW_SECONDS \
      AUTH_THROTTLE_MAX_ENTRIES AUTH_THROTTLE_DISABLED; do
      if ! grep -qE "^${key}=" .env.example; then env_example=0; fi
    done
    emit R7_ENV_EXAMPLE "$env_example"

    ok=$([ "$doc_429" = 1 ] && [ "$doc_config" = 1 ] && [ "$doc_cancel_429" = 1 ] \
      && [ "$env_example" = 1 ] && echo 1 || echo 0)
    emit R7_OK "$ok"
    [ "$ok" = "1" ] || MODE_FAIL=1
    finish_artifact "$ARTIFACT"
    ;;
  r8)
    ARTIFACT="$OUT_DIR/R8-existing-regression.txt"
    test_db_env
    cancel_rc=0
    run_go_test "R8-cancel" ./handlers '^TestAccountCancel.*3168$' "$WORK/r8-cancel.log" || { cancel_rc=1; MODE_FAIL=1; }
    emit R8_EXISTING_CANCEL "$([ "$cancel_rc" = 0 ] && echo 1 || echo 0)"
    login_rc=0
    run_go_test "R8-login" ./handlers '^(TestPCIdleR12_WeappLoginUnaffected|TestBindErrorMessages2604)$' "$WORK/r8-login.log" || { login_rc=1; MODE_FAIL=1; }
    emit R8_EXISTING_LOGIN "$([ "$login_rc" = 0 ] && echo 1 || echo 0)"
    if compile_smoke "$WORK/r8-compile.log" "$WORK/r8-build.log"; then
      emit R8_COMPILE_SMOKE 1
    else
      emit R8_COMPILE_SMOKE 0
      MODE_FAIL=1
    fi
    ok=$([ "$MODE_FAIL" = 0 ] && echo 1 || echo 0)
    emit R8_OK "$ok"
    [ "$ok" = "1" ] || MODE_FAIL=1
    finish_artifact "$ARTIFACT"
    ;;
esac
