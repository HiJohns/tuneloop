#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3270.sh — evidence runner for #3270
#   IAM password grant 返回 423 账号锁定后，登录/注销的映射契约
#
# 用法：bash scripts/verify-3270.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3270/R1-login-lockout.txt
#       POST /api/auth/login：IAM 密码授权 423 + `remaining_seconds:1800` +
#       `Retry-After: 1800` → HTTP 423 + `42300` + `Retry-After` 头 +
#       `data.reason=account_locked` + `data.retry_after_seconds=1800` +
#       message 含 1800；响应体不含 `40001`/「参数有误」。
#   r2  docs/evidence/3270/R2-login-mapping-regression.txt
#       表驱动 401→40006 / 403→40007 / 410→40008 / 500→502+50001 不回归；
#       423 缺 `remaining_seconds` 时仍 423/42300 + `Retry-After: 1` + 文案不带秒数；
#       423 不计入本地凭据频控（该账号失败计数 0）。
#   r3  docs/evidence/3270/R3-cancel-lockout.txt
#       POST /api/user/account/cancel 密码二次确认：423 → 423/42300 +
#       `Retry-After: 1800`，IAM 写 0 次、本地行不变；401 仍 40923；泛化 IAM
#       错误仍 502/50000；并验证生产 `VerifyPassword` 把 423 映射成哨兵。
#   r4  docs/evidence/3270/R4-docs-and-maps.txt
#       api.md 的 423/42300 契约（§2.4.2 行 + 新 §2.4.4）与两端码表 42300 行；
#       双端文案逐字一致 + #2480 平价脚本 exit 0（静态核验）。
#   r5  docs/evidence/3270/R5-build-lint.txt
#       `go build ./...` + `go test ./... -run '^$'` 编译冒烟 + 两个改动前端
#       文件的 ESLint `no-undef` 计数。
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance 3270`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact（其余行未落盘时对账必然 FAIL，属预期）。
#   * 重命令（go test / go build）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量套件（P20）：只跑 `-run` 定向用例与 `-run '^$'` 编译冒烟。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），脚本不写死主机名；数据库不可达时
#   `go test` 直接非 0（禁 skip），不静默判绿。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3270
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
FIX_COMMIT_PIN="bd6e66c9713a0f8bff7c17fbf0847d04cdbf4bc3"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3168/#3214 同口径的 15433 实例），绝不连开发库。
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

PROVENANCE="$WORK/provenance.txt"
if ! verify_lib_provenance "$ISSUE" > "$PROVENANCE"; then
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

# pick NAME LOGFILE — 取用例最后一次输出的 `#3270 NAME=<int>`。
pick() {
  local name="$1" file="$2" value
  value="$(grep -oE "#3270 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--1}"
}

# emit_tokens LOGFILE NAME... — 每个 token 从用例观测值写入 artifact。
emit_tokens() {
  local log="$1" name value
  shift
  for name in "$@"; do
    value="$(pick "$name" "$log")"
    emit "$name" "$value" || MODE_FAIL=1
    [ "$value" = "-1" ] && MODE_FAIL=1
  done
  return 0
}

MODE_FAIL=0

# run_go_test <label> <package> <run-regex> <logfile>
run_go_test() {
  local label="$1" pkg="$2" selector="$3" log="$4"
  test_db_env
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
    LOG="$WORK/r1.log"
    run_go_test "R1" ./handlers 'TestLoginLockout3270' "$LOG" || MODE_FAIL=1
    emit_tokens "$LOG" R1_LOCK_HTTP R1_LOCK_CODE R1_LOCK_RETRY_AFTER \
      R1_LOCK_DATA_RETRY R1_LOCK_MSG_SECONDS R1_LOCK_MSG_FORBIDDEN
    finish_artifact "$OUT_DIR/R1-login-lockout.txt"
    ;;

  r2)
    LOG="$WORK/r2.log"
    run_go_test "R2" ./handlers 'TestLoginStatusMapping3270' "$LOG" || MODE_FAIL=1
    emit_tokens "$LOG" R2_UNAUTHORIZED_CODE R2_FORBIDDEN_CODE R2_GONE_CODE \
      R2_TRANSPORT_HTTP R2_TRANSPORT_CODE R2_LOCK_THROTTLE_FAILURES \
      R2_LOCK_NO_REMAINING_RETRY
    finish_artifact "$OUT_DIR/R2-login-mapping-regression.txt"
    ;;

  r3)
    LOG="$WORK/r3.log"
    run_go_test "R3" ./handlers 'TestCancelLockout3270' "$LOG" || MODE_FAIL=1
    emit_tokens "$LOG" R3_LOCK_HTTP R3_LOCK_CODE R3_LOCK_RETRY_AFTER \
      R3_LOCK_IAM_WRITES R3_LOCK_LOCAL_ROWS R3_BADPASSWORD_CODE R3_TRANSPORT_CODE
    finish_artifact "$OUT_DIR/R3-cancel-lockout.txt"
    ;;

  r4)
    API_DOC="docs/spec/api/api.md"
    PC_MAP="frontend-pc/src/services/errorMessages.js"
    MOBILE_MAP="frontend-mobile/src/services/errorMessages.js"

    rows="$(grep -cE '^\|.*42300' "$API_DOC" 2>/dev/null || true)"
    section="$(awk '
      /^#### 2\.4\.3/ { c = NR }
      /^#### 2\.4\.4/ { a = NR }
      /^### 2\.5/ { b = NR }
      END { print (a && c && a > c && b && a < b) ? 1 : 0 }
    ' "$API_DOC" 2>/dev/null)"
    pc_rows="$(grep -cE "^[[:space:]]*42300:" "$PC_MAP" 2>/dev/null || true)"
    mobile_rows="$(grep -cE "^[[:space:]]*42300:" "$MOBILE_MAP" 2>/dev/null || true)"

    # 双端文案逐字一致（#2480 平价脚本不覆盖 42300，这里单列断言）。
    pc_text="$(grep -E "^[[:space:]]*42300:" "$PC_MAP" | sed -E "s/.*42300:[[:space:]]*'([^']*)'.*/\1/" | head -1)"
    mobile_text="$(grep -E "^[[:space:]]*42300:" "$MOBILE_MAP" | sed -E "s/.*42300:[[:space:]]*'([^']*)'.*/\1/" | head -1)"
    if [ -n "$pc_text" ] && [ "$pc_text" = "$mobile_text" ]; then
      info "code map text parity: identical"
    else
      info "code map text parity: MISMATCH pc='${pc_text}' mobile='${mobile_text}'"
      MODE_FAIL=1
    fi

    node scripts/check-error-message-parity-2480.mjs > "$WORK/parity.log" 2>&1
    parity_rc=$?
    sed -n '1,10p' "$WORK/parity.log" | sed 's/^/# parity /' | tee -a "$BODY"
    [ "$parity_rc" -ne 0 ] && MODE_FAIL=1

    emit R4_API_DOC_42300_ROWS "${rows:-0}" || MODE_FAIL=1
    emit R4_API_DOC_SECTION "${section:-0}" || MODE_FAIL=1
    emit R4_PC_MAP_42300 "${pc_rows:-0}" || MODE_FAIL=1
    emit R4_MOBILE_MAP_42300 "${mobile_rows:-0}" || MODE_FAIL=1
    emit R4_PARITY_EXIT "$parity_rc" || MODE_FAIL=1

    [ "${rows:-0}" = "3" ] || MODE_FAIL=1
    [ "${section:-0}" = "1" ] || MODE_FAIL=1
    [ "${pc_rows:-0}" = "1" ] || MODE_FAIL=1
    [ "${mobile_rows:-0}" = "1" ] || MODE_FAIL=1
    finish_artifact "$OUT_DIR/R4-docs-and-maps.txt"
    ;;

  r5)
    BUILD_LOG="$WORK/build.log"
    SMOKE_LOG="$WORK/smoke.log"
    test_db_env

    (
      cd "$REPO/backend" || exit 2
      heavy go build ./...
    ) > "$BUILD_LOG" 2>&1
    build_rc=$?
    [ "$build_rc" -ne 0 ] && { tail -n 20 "$BUILD_LOG" | sed 's/^/# build /' | tee -a "$BODY"; MODE_FAIL=1; }

    (
      cd "$REPO/backend" || exit 2
      heavy go test ./... -run '^$' -count=1
    ) > "$SMOKE_LOG" 2>&1
    smoke_rc=$?
    [ "$smoke_rc" -ne 0 ] && { tail -n 20 "$SMOKE_LOG" | sed 's/^/# smoke /' | tee -a "$BODY"; MODE_FAIL=1; }

    PC_JSON="$WORK/eslint-pc.json"
    MOBILE_JSON="$WORK/eslint-mobile.json"
    ( cd "$REPO/frontend-pc" && ./node_modules/.bin/eslint -f json src/services/errorMessages.js ) > "$PC_JSON" 2>"$WORK/eslint-pc.err"
    pc_rc=$?
    ( cd "$REPO/frontend-mobile" && ./node_modules/.bin/eslint -f json src/services/errorMessages.js ) > "$MOBILE_JSON" 2>"$WORK/eslint-mobile.err"
    mobile_rc=$?

    read -r eslint_files eslint_undef eslint_ok <<EOF
$(python3 - "$PC_JSON" "$MOBILE_JSON" <<'PY'
import json, sys
files = undef = 0
ok = 1
for path in sys.argv[1:]:
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except Exception:
        ok = 0
        continue
    if not isinstance(data, list):
        ok = 0
        continue
    files += len(data)
    for result in data:
        for msg in result.get("messages") or []:
            if msg.get("ruleId") == "no-undef":
                undef += 1
print(files, undef, ok)
PY
)
EOF

    if [ "$eslint_ok" != "1" ]; then
      info "eslint failed to produce JSON (pc_rc=$pc_rc mobile_rc=$mobile_rc)"
      sed -n '1,5p' "$WORK/eslint-pc.err" "$WORK/eslint-mobile.err" | sed 's/^/# eslint /' | tee -a "$BODY"
      MODE_FAIL=1
    fi

    emit R5_BUILD_EXIT "$build_rc" || MODE_FAIL=1
    emit R5_COMPILE_SMOKE_EXIT "$smoke_rc" || MODE_FAIL=1
    emit R5_ESLINT_UNDEF "${eslint_undef:-999}" || MODE_FAIL=1
    emit R5_ESLINT_FILES "${eslint_files:-0}" || MODE_FAIL=1

    [ "$build_rc" = "0" ] || MODE_FAIL=1
    [ "$smoke_rc" = "0" ] || MODE_FAIL=1
    [ "${eslint_undef:-999}" = "0" ] || MODE_FAIL=1
    [ "${eslint_files:-0}" = "2" ] || MODE_FAIL=1
    finish_artifact "$OUT_DIR/R5-build-lint.txt"
    ;;
esac
