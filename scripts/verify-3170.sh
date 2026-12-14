#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3170.sh — evidence runner for #3170
#   后端：评测停用开关的服务端契约（requires_assessment / credit_assessment.enabled）
#
# 用法：bash scripts/verify-3170.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]
#   r1  docs/evidence/3170/R1-order-disabled.txt
#       停用下单（单品 full）：DB credit_state='' + 响应 requires_assessment=false
#       → R1_ORDER_HTTP / R1_ORDER_CREDIT_STATE_EMPTY / R1_ORDER_REQUIRES_FALSE
#   r2  docs/evidence/3170/R2-batch-disabled.txt
#       停用批量下单：逐单 requires_assessment=false + 两条订单 '' 
#       → R2_BATCH_HTTP / R2_BATCH_REQUIRES_FALSE / R2_BATCH_STATES_EMPTY
#   r3  docs/evidence/3170/R3-status-disabled.txt
#       停用 credit-status：requires_assessment=false 且 provider QueryOrder 0 次
#       → R3_STATUS_HTTP / R3_STATUS_REQUIRES_FALSE / R3_PROVIDER_QUERY_CALLS
#   r4  docs/evidence/3170/R4-assessment-disabled.txt
#       停用评测端点：full/reduced/zero 三档 400/40002「信用评测已停用」+ 零建单零写入
#       → R4_<TIER>_HTTP / R4_<TIER>_CODE / R4_PROVIDER_CREATE_CALLS / R4_SERVICE_NO_EMPTY
#   r5  docs/evidence/3170/R5-config-capability.txt
#       GET /api/config 能力位：停用 false / 启用 true / face_verify 不回归
#       → R5_DISABLED_FALSE / R5_ENABLED_TRUE / R5_FACE_VERIFY_PRESENT
#   r6  docs/evidence/3170/R6-enabled-regression.txt
#       启用回归：下单落 pending + requires_assessment=true + 评测可发起落服务单号
#       → R6_ORDER_STATE_PENDING / R6_ORDER_REQUIRES_TRUE / R6_ASSESS_HTTP / R6_ASSESS_SERVICE_NO
#   r7  docs/evidence/3170/R7-pay-gate-disabled.txt
#       停用支付闸门三档放行 + 启用对照 full 未评测 40320（证明断言非恒真）
#       → R7_PAY_FULL_CODE / R7_PAY_REDUCED_CODE / R7_PAY_ZERO_CODE / R7_CONTROL_CODE
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。兄弟行 artifact 未落盘时对账必然 FAIL（预期）：
#     生成证据时按 r1→r7 顺序跑完，再跑一遍即可全绿。
#   * token 一律从 `go test -v` 的 t.Logf 输出采集，不手抄。
#   * 重命令（go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例。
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
    r[1-7]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3170.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3170.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3170
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
TOOLCHAIN="${TOOLCHAIN:-go1.25.0}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="46fb748a77243ed73adaec51c034391c0dc14027"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 平台钉定：backend/go.mod 要求 go 1.25.0（#3042 口径），取不到即 fail-closed。
export GOTOOLCHAIN="$TOOLCHAIN"
if ! go version 2>/dev/null | grep -q "go1\.25\.0"; then
  echo "INFRA:TOOLCHAIN_UNAVAILABLE (need $TOOLCHAIN)" >&2
  exit 2
fi

# 一次性测试库（与 #3136/#3156 同口径的 15433 实例），绝不连开发库。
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
  # 本机 /tmp 可能是 tmpfs（<1GB），Go 链接会 ENOSPC；构建临时目录落到 $HOME。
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

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**改动。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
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
GUARD_RC=0

run_go_test() { # <label> <pkg> <run-regex> <logfile>
  local label="$1" pkg="$2" selector="$3" log="$4"
  (
    cd "$REPO/backend" || exit 2
    heavy go test "$pkg" -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -8
  # 零用例守卫：选择器零匹配时 go test 仍可能 exit 0（#2852 / #2918）。
  if [ -x "$REPO/scripts/go-test-guard.sh" ]; then
    bash "$REPO/scripts/go-test-guard.sh" --log "$log.clean" "$label" \
      | sed "s/^/# $label guard: /" | tee -a "$BODY" | tail -3
    GUARD_RC=${PIPESTATUS[0]}
    if [ "$rc" = "0" ] && [ "$GUARD_RC" != "0" ]; then
      rc=1
    fi
  fi
  return $rc
}

case_common_headers() { # <title>
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "GOTOOLCHAIN=$GOTOOLCHAIN"
  info "$1"
}

row_r1() {
  ARTIFACT="$OUT_DIR/R1-order-disabled.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3170 R1：停用下单（单品 full）→ credit_state='' + requires_assessment=false"

  local rc
  run_go_test "R1" ./handlers '^TestCreditAssessmentDisabledOrderCreate3163$' "$WORK/r1.log"
  rc=$?

  local http state_empty requires_false ok=1
  http="$(pick R1_ORDER_HTTP "$WORK/r1.log.clean")"
  state_empty="$(pick R1_ORDER_CREDIT_STATE_EMPTY "$WORK/r1.log.clean")"
  requires_false="$(pick R1_ORDER_REQUIRES_FALSE "$WORK/r1.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R1_ORDER_HTTP 201 "$http" || ok=0
  check R1_ORDER_CREDIT_STATE_EMPTY 1 "$state_empty" || ok=0
  check R1_ORDER_REQUIRES_FALSE 1 "$requires_false" || ok=0

  emit R1_ORDER_HTTP "$http" || ok=0
  emit R1_ORDER_CREDIT_STATE_EMPTY "$state_empty" || ok=0
  emit R1_ORDER_REQUIRES_FALSE "$requires_false" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-batch-disabled.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3170 R2：停用批量下单 → data.orders[i].requires_assessment=false + 两条 credit_state=''"

  local rc
  run_go_test "R2" ./handlers '^TestCreditAssessmentDisabledBatch3163$' "$WORK/r2.log"
  rc=$?

  local http requires_false states_empty ok=1
  http="$(pick R2_BATCH_HTTP "$WORK/r2.log.clean")"
  requires_false="$(pick R2_BATCH_REQUIRES_FALSE "$WORK/r2.log.clean")"
  states_empty="$(pick R2_BATCH_STATES_EMPTY "$WORK/r2.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R2_BATCH_HTTP 201 "$http" || ok=0
  check R2_BATCH_REQUIRES_FALSE 2 "$requires_false" || ok=0
  check R2_BATCH_STATES_EMPTY 2 "$states_empty" || ok=0

  emit R2_BATCH_HTTP "$http" || ok=0
  emit R2_BATCH_REQUIRES_FALSE "$requires_false" || ok=0
  emit R2_BATCH_STATES_EMPTY "$states_empty" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-status-disabled.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3170 R3：停用 credit-status → requires_assessment=false 且 provider QueryOrder 0 次"

  local rc
  run_go_test "R3" ./handlers '^TestCreditAssessmentDisabledStatus3163$' "$WORK/r3.log"
  rc=$?

  local http requires_false query_calls ok=1
  http="$(pick R3_STATUS_HTTP "$WORK/r3.log.clean")"
  requires_false="$(pick R3_STATUS_REQUIRES_FALSE "$WORK/r3.log.clean")"
  query_calls="$(pick R3_PROVIDER_QUERY_CALLS "$WORK/r3.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R3_STATUS_HTTP 200 "$http" || ok=0
  check R3_STATUS_REQUIRES_FALSE 1 "$requires_false" || ok=0
  check R3_PROVIDER_QUERY_CALLS 0 "$query_calls" || ok=0

  emit R3_STATUS_HTTP "$http" || ok=0
  emit R3_STATUS_REQUIRES_FALSE "$requires_false" || ok=0
  emit R3_PROVIDER_QUERY_CALLS "$query_calls" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r4() {
  ARTIFACT="$OUT_DIR/R4-assessment-disabled.txt"
  BODY="$WORK/r4.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3170 R4：停用评测端点 → full/reduced/zero 三档 400/40002，零建单零写入"

  local rc
  run_go_test "R4" ./handlers '^TestCreditAssessmentDisabledAssessment3163$' "$WORK/r4.log"
  rc=$?

  local full_http full_code reduced_http reduced_code zero_http zero_code create_calls service_empty ok=1
  full_http="$(pick R4_FULL_HTTP "$WORK/r4.log.clean")"
  full_code="$(pick R4_FULL_CODE "$WORK/r4.log.clean")"
  reduced_http="$(pick R4_REDUCED_HTTP "$WORK/r4.log.clean")"
  reduced_code="$(pick R4_REDUCED_CODE "$WORK/r4.log.clean")"
  zero_http="$(pick R4_ZERO_HTTP "$WORK/r4.log.clean")"
  zero_code="$(pick R4_ZERO_CODE "$WORK/r4.log.clean")"
  create_calls="$(pick R4_PROVIDER_CREATE_CALLS "$WORK/r4.log.clean")"
  service_empty="$(pick R4_SERVICE_NO_EMPTY "$WORK/r4.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R4_FULL_HTTP 400 "$full_http" || ok=0
  check R4_FULL_CODE 40002 "$full_code" || ok=0
  check R4_REDUCED_HTTP 400 "$reduced_http" || ok=0
  check R4_REDUCED_CODE 40002 "$reduced_code" || ok=0
  check R4_ZERO_HTTP 400 "$zero_http" || ok=0
  check R4_ZERO_CODE 40002 "$zero_code" || ok=0
  check R4_PROVIDER_CREATE_CALLS 0 "$create_calls" || ok=0
  check R4_SERVICE_NO_EMPTY 3 "$service_empty" || ok=0

  emit R4_FULL_HTTP "$full_http" || ok=0
  emit R4_FULL_CODE "$full_code" || ok=0
  emit R4_REDUCED_HTTP "$reduced_http" || ok=0
  emit R4_REDUCED_CODE "$reduced_code" || ok=0
  emit R4_ZERO_HTTP "$zero_http" || ok=0
  emit R4_ZERO_CODE "$zero_code" || ok=0
  emit R4_PROVIDER_CREATE_CALLS "$create_calls" || ok=0
  emit R4_SERVICE_NO_EMPTY "$service_empty" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-config-capability.txt"
  BODY="$WORK/r5.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3170 R5：GET /api/config 能力位 credit_assessment.enabled（停用 false / 启用 true）"

  local rc
  run_go_test "R5" . '^TestAppConfigCreditAssessment3163$' "$WORK/r5.log"
  rc=$?

  local disabled_false enabled_true face_present ok=1
  disabled_false="$(pick R5_DISABLED_FALSE "$WORK/r5.log.clean")"
  enabled_true="$(pick R5_ENABLED_TRUE "$WORK/r5.log.clean")"
  face_present="$(pick R5_FACE_VERIFY_PRESENT "$WORK/r5.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R5_DISABLED_FALSE 1 "$disabled_false" || ok=0
  check R5_ENABLED_TRUE 1 "$enabled_true" || ok=0
  check R5_FACE_VERIFY_PRESENT 1 "$face_present" || ok=0

  emit R5_DISABLED_FALSE "$disabled_false" || ok=0
  emit R5_ENABLED_TRUE "$enabled_true" || ok=0
  emit R5_FACE_VERIFY_PRESENT "$face_present" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r6() {
  ARTIFACT="$OUT_DIR/R6-enabled-regression.txt"
  BODY="$WORK/r6.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3170 R6：启用回归（下单 pending + requires_assessment=true；评测端点可发起）"

  local rc
  run_go_test "R6" ./handlers '^TestCreditAssessmentEnabledRegression3163$' "$WORK/r6.log"
  rc=$?

  local state_pending requires_true assess_http assess_service ok=1
  state_pending="$(pick R6_ORDER_STATE_PENDING "$WORK/r6.log.clean")"
  requires_true="$(pick R6_ORDER_REQUIRES_TRUE "$WORK/r6.log.clean")"
  assess_http="$(pick R6_ASSESS_HTTP "$WORK/r6.log.clean")"
  assess_service="$(pick R6_ASSESS_SERVICE_NO "$WORK/r6.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R6_ORDER_STATE_PENDING 1 "$state_pending" || ok=0
  check R6_ORDER_REQUIRES_TRUE 1 "$requires_true" || ok=0
  check R6_ASSESS_HTTP 200 "$assess_http" || ok=0
  check R6_ASSESS_SERVICE_NO 1 "$assess_service" || ok=0

  emit R6_ORDER_STATE_PENDING "$state_pending" || ok=0
  emit R6_ORDER_REQUIRES_TRUE "$requires_true" || ok=0
  emit R6_ASSESS_HTTP "$assess_http" || ok=0
  emit R6_ASSESS_SERVICE_NO "$assess_service" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r7() {
  ARTIFACT="$OUT_DIR/R7-pay-gate-disabled.txt"
  BODY="$WORK/r7.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3170 R7：停用支付闸门三档放行（无 40320）+ 启用对照 40320"

  local rc
  run_go_test "R7" ./handlers '^TestCreditAssessmentDisabledPayGate3163$' "$WORK/r7.log"
  rc=$?

  local full_code reduced_code zero_code control_code ok=1
  full_code="$(pick R7_PAY_FULL_CODE "$WORK/r7.log.clean")"
  reduced_code="$(pick R7_PAY_REDUCED_CODE "$WORK/r7.log.clean")"
  zero_code="$(pick R7_PAY_ZERO_CODE "$WORK/r7.log.clean")"
  control_code="$(pick R7_CONTROL_CODE "$WORK/r7.log.clean")"

  [ "$rc" = "0" ] || ok=0
  check R7_PAY_FULL_CODE 20000 "$full_code" || ok=0
  check R7_PAY_REDUCED_CODE 20000 "$reduced_code" || ok=0
  check R7_PAY_ZERO_CODE 20000 "$zero_code" || ok=0
  check R7_CONTROL_CODE 40320 "$control_code" || ok=0

  emit R7_PAY_FULL_CODE "$full_code" || ok=0
  emit R7_PAY_REDUCED_CODE "$reduced_code" || ok=0
  emit R7_PAY_ZERO_CODE "$zero_code" || ok=0
  emit R7_CONTROL_CODE "$control_code" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

# --- 逐行执行 -----------------------------------------------------------------
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
  GUARD_RC=0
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
