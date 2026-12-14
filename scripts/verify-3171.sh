#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3171.sh — evidence runner for #3171
#   零押金门槛改为「身份证正反面 + 人脸核身 + 第二证件（已审核）」
#
# 用法：bash scripts/verify-3171.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]
#   r1  docs/evidence/3171/R1-eligibility-rules.txt
#       资格函数九组夹具：双证齐 / 缺正面 / 缺反面 / 未实名 / 无第二证件 /
#       第二证件未审核 / credit=599 + 学生证 / other 类型 / 用户不存在。
#   r2  docs/evidence/3171/R2-eligibility-endpoint.txt
#       `GET /api/user/deposit-waiver/eligibility`：新 reason 词表、无 credit_score /
#       min_credit_score、含 id_card_ready、无档案 profile_not_ready、未登录 40001。
#   r3  docs/evidence/3171/R3-zero-gate-single.txt
#       单品 zero 档：合格 201/tier=zero/deposit=0；未审核 / 未上传 → 403/40301 且零落库；
#       缺反面 / 未实名 → 403/40310（实名门禁先拦）。
#   r4  docs/evidence/3171/R4-zero-gate-batch.txt
#       批量 zero 档：不合格 403/40301 零落库；合格 2 单；混合车全押金件不被误拦；
#       `waiverChecked` 只缓存通过结果（源码结构断言）。
#   r5  docs/evidence/3171/R5-full-tier-regression.txt
#       full 档不受门槛影响；reduced internal 继承新资格；credit=599 零押仍放行。
#   r6  docs/evidence/3171/R6-cleanup-and-build.txt
#       生产代码 + `.env.example` 旧词表/常量零残留、`go build ./...`、编译冒烟、
#       翻转用例全绿、被改签名的邻居用例（TestSecondDocRetire3162Waiver）全绿。
#   r7  docs/evidence/3171/R7-legacy-tier-flip.txt
#       `deposit_tiers_2321_test.go` 零押档子测试改名 + 第二证件未审核反例 + 批量混合车。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。兄弟行 artifact 未落盘时对账必然 FAIL（预期）：
#     生成证据时按 r1→r7 顺序跑完，再跑一遍即可全绿。
#   * 重命令（go build / go test）逐条经 heavy-run.sh 走 host 锁，锁只包单条命令。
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
      echo "usage: bash scripts/verify-3171.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3171.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3171
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"
# shellcheck disable=SC1091
. "$REPO/scripts/go-test-guard.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log -1 --format=%H --grep="^fix(issue-$ISSUE)" 2>/dev/null || true)"
fi
# fix commit 不存在的分支上（只剩 feat）时回落到 HEAD，保持 runner 可用。
export FIX_REF="${FIX_REF:-HEAD}"

# 一次性测试库（与 #3136/#3162 同口径的 15433 实例），绝不连开发库。
test_db_env() {
  export PATH="/home/coder/bin:$PATH"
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
# 改动，否则重跑上一个模式会把下一个模式判成 dirty。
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

strip_ansi() { sed -E $'s/\x1b\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3171 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3171 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# check NAME WANT ACTUAL — 记录一行可读的比对结论（不产生 token）。
MODE_FAIL=0
check() {
  local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then
    info "OK $name=$got"
    return 0
  fi
  info "MISMATCH $name want=$want got=$got"
  MODE_FAIL=1
  return 1
}

run_go_test() { # <label> <run-regex> <logfile>
  local label="$1" selector="$2" log="$3"
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -10
  return $rc
}

case_common_headers() { # <title>
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "$1"
}

# row_tokens <log> <label:expected>... — 逐条比对并 emit。
row_tokens() {
  local log="$1" v
  shift
  for spec in "$@"; do
    v="$(pick "${spec%%:*}" "$log")"
    check "${spec%%:*}" "${spec##*:}" "$v" || true
    emit "${spec%%:*}" "$v"
  done
}

# ---------------------------------------------------------------------------
# R1 — 资格四条判定（含旧口径放行）
# ---------------------------------------------------------------------------
row_r1() {
  ARTIFACT="$OUT_DIR/R1-eligibility-rules.txt"
  BODY="$WORK/r1.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3171 R1：EvaluateDepositWaiverEligibility 只有四条证件判定"

  local rc log
  run_go_test "ELIG" '^TestDepositWaiver3171EligibilityRules$' "$WORK/r1.log"
  rc=$?
  info "go test ./handlers -run '^TestDepositWaiver3171EligibilityRules\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  log="$WORK/r1.log.clean"
  if ! gtg_verify_log "$log" "3171-r1"; then MODE_FAIL=1; fi

  row_tokens "$log" \
    ELIG_BASELINE:1 \
    ELIG_FRONT_MISSING:1 \
    ELIG_BACK_MISSING:1 \
    ELIG_FACE_MISSING:1 \
    ELIG_SECOND_MISSING:1 \
    ELIG_SECOND_UNVERIFIED:1 \
    ELIG_CREDIT_599_ELIGIBLE:1 \
    ELIG_TYPE_WORK_ELIGIBLE:1 \
    ELIG_USER_NOT_FOUND:1
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R2 — 资格接口响应契约（新词表、删信用分字段）
# ---------------------------------------------------------------------------
row_r2() {
  ARTIFACT="$OUT_DIR/R2-eligibility-endpoint.txt"
  BODY="$WORK/r2.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3171 R2：GET /api/user/deposit-waiver/eligibility 新词表 + 无信用分字段"

  local rc log
  run_go_test "EP" '^TestDepositWaiver3171EligibilityEndpoint$' "$WORK/r2.log"
  rc=$?
  info "go test ./handlers -run '^TestDepositWaiver3171EligibilityEndpoint\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  log="$WORK/r2.log.clean"
  if ! gtg_verify_log "$log" "3171-r2"; then MODE_FAIL=1; fi

  row_tokens "$log" \
    EP_OK_CODE:20000 \
    EP_OK_ELIGIBLE:1 \
    EP_REASON_SET:1 \
    EP_NO_CREDIT_SCORE:1 \
    EP_NO_MIN_CREDIT:1 \
    EP_ID_CARD_READY:1 \
    EP_PROFILE_NOT_READY:1 \
    EP_GUEST_CODE:40001
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R3 — zero 档单品下单闸门（新门槛 + 零落库 + 实名门禁优先）
# ---------------------------------------------------------------------------
row_r3() {
  ARTIFACT="$OUT_DIR/R3-zero-gate-single.txt"
  BODY="$WORK/r3.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3171 R3：POST /api/user/orders 零押档强制双证资格（40301），实名门禁 40310 先拦"

  local rc log
  run_go_test "ZERO" '^TestDepositWaiver3171ZeroGateSingle$' "$WORK/r3.log"
  rc=$?
  info "go test ./handlers -run '^TestDepositWaiver3171ZeroGateSingle\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  log="$WORK/r3.log.clean"
  if ! gtg_verify_log "$log" "3171-r3"; then MODE_FAIL=1; fi

  row_tokens "$log" \
    ZERO_OK_HTTP:201 \
    ZERO_OK_TIER_IS_ZERO:1 \
    ZERO_OK_DEPOSIT_YUAN:0 \
    ZERO_SECOND_MISSING_CODE:40301 \
    ZERO_SECOND_MISSING_REASON:1 \
    ZERO_SECOND_UNVERIFIED_CODE:40301 \
    ZERO_BLOCKED_ORDER_ROWS:0 \
    ZERO_IDENTITY_GATE_CODE:40310 \
    ZERO_MSG_HAS_SECOND_DOC:1 \
    ZERO_MSG_NO_CREDIT_WORD:1
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R4 — zero 档批量下单闸门 + waiverChecked 缓存
# ---------------------------------------------------------------------------
row_r4() {
  ARTIFACT="$OUT_DIR/R4-zero-gate-batch.txt"
  BODY="$WORK/r4.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3171 R4：POST /api/user/orders/batch 零押档闸门（40301）+ 只缓存通过结果"

  local rc log
  run_go_test "BATCH" '^TestDepositWaiver3171ZeroGateBatch$' "$WORK/r4.log"
  rc=$?
  info "go test ./handlers -run '^TestDepositWaiver3171ZeroGateBatch\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  log="$WORK/r4.log.clean"
  if ! gtg_verify_log "$log" "3171-r4"; then MODE_FAIL=1; fi

  # 源码结构断言：`waiverChecked = true` 必须在失败分支 return 之后。
  local start chk set wired=0
  start="$(grep -n 'if depositTier == models.DepositTierZero && !waiverChecked' backend/handlers/user_rental.go 2>/dev/null | head -1 | cut -d: -f1)"
  if [ -n "$start" ]; then
    chk="$(awk -v s="$start" 'NR>=s && /checkDepositWaiverEligibility/ {print NR; exit}' backend/handlers/user_rental.go)"
    set="$(awk -v s="$start" 'NR>=s && /waiverChecked = true/ {print NR; exit}' backend/handlers/user_rental.go)"
    if [ -n "$chk" ] && [ -n "$set" ] && [ "$set" -gt "$chk" ]; then wired=1; fi
  fi
  check WAIVER_CACHE_WIRED 1 "$wired" || true
  emit WAIVER_CACHE_WIRED "$wired"

  row_tokens "$log" \
    BATCH_ZERO_BLOCKED_CODE:40301 \
    BATCH_ZERO_BLOCKED_ORDERS:0 \
    BATCH_ZERO_OK_HTTP:201 \
    BATCH_ZERO_OK_ORDERS:2 \
    BATCH_MIXED_FULL_UNBLOCKED:1
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R5 — full 档回归 + reduced internal 继承 + 信用分不再参与
# ---------------------------------------------------------------------------
row_r5() {
  ARTIFACT="$OUT_DIR/R5-full-tier-regression.txt"
  BODY="$WORK/r5.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3171 R5：full 档不变；reduced internal 继承新资格；credit=599 零押放行"

  local rc log
  run_go_test "REGRESS" '^TestDepositWaiver3171FullTierRegression$' "$WORK/r5.log"
  rc=$?
  info "go test ./handlers -run '^TestDepositWaiver3171FullTierRegression\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  log="$WORK/r5.log.clean"
  if ! gtg_verify_log "$log" "3171-r5"; then MODE_FAIL=1; fi

  row_tokens "$log" \
    FULL_NO_SECOND_DOC_CODE:20000 \
    FULL_NO_SECOND_DOC_DEPOSIT_YUAN:500 \
    REDUCED_INTERNAL_NO_SECOND_CODE:40301 \
    REDUCED_INTERNAL_NO_SECOND_ORDERS:0 \
    CREDIT_599_ZERO_CODE:20000
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R6 — 旧词表清零（生产代码口径）+ 编译 + 翻转用例 + 邻居用例
# ---------------------------------------------------------------------------
stale_hits() { # <extended-regexp>
  local p="$1" prod
  prod="$(git grep -h -E "$p" -- 'backend/**/*.go' ':!backend/**/*_test.go' 2>/dev/null || true)"
  {
    [ -n "$prod" ] && printf '%s\n' "$prod"
    grep -hE "$p" .env.example 2>/dev/null || true
  } | grep -c . || true
}

row_r6() {
  ARTIFACT="$OUT_DIR/R6-cleanup-and-build.txt"
  BODY="$WORK/r6.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3171 R6：生产代码+.env.example 旧词表零残留；build/编译冒烟/翻转/邻居用例全绿"

  local v
  for spec in \
    "STALE_ENV_REF:DEPOSIT_WAIVER_MIN_CREDIT" \
    "STALE_CREDIT_REASON:credit_below_threshold" \
    "STALE_TYPE_REASON:identity_not_student_or_teacher" \
    "STALE_MIN_CREDIT_FIELD:min_credit_score"; do
    v="$(stale_hits "${spec##*:}")"
    case "$v" in ''|*[!0-9]*) v=-1 ;; esac
    check "${spec%%:*}" 0 "$v" || true
    emit "${spec%%:*}" "$v"
  done

  local build_log build_rc smoke_log smoke_rc
  build_log="$WORK/r6-build.log"
  ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1
  build_rc=$?
  strip_ansi "$build_log" | tail -10 | sed 's/^/# BUILD /' | tee -a "$BODY"
  info "go build ./... exit=$build_rc"
  [ "$build_rc" = "0" ] || MODE_FAIL=1
  emit BUILD_EXIT "$build_rc"

  smoke_log="$WORK/r6-smoke.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^$' -count=1 ) > "$smoke_log" 2>&1
  smoke_rc=$?
  strip_ansi "$smoke_log" | tail -5 | sed 's/^/# SMOKE /' | tee -a "$BODY"
  info "go test ./handlers -run '^\$' (compile smoke) exit=$smoke_rc"
  [ "$smoke_rc" = "0" ] || MODE_FAIL=1
  emit COMPILE_SMOKE_EXIT "$smoke_rc"

  local flipped_rc neighbor_rc
  run_go_test "FLIPPED" '^(TestDepositWaiverEligibilityRules|TestDepositWaiverEligibilityEndpoint|TestCreateOrder_DepositWaiverGate|TestBatchCreateOrder_DepositWaiverGate)$' "$WORK/r6-flipped.log"
  flipped_rc=$?
  info "go test ./handlers -run '<flipped 4 cases>' exit=$flipped_rc"
  [ "$flipped_rc" = "0" ] || MODE_FAIL=1
  if ! gtg_verify_log "$WORK/r6-flipped.log.clean" "3171-r6-flipped"; then MODE_FAIL=1; fi
  emit FLIPPED_TESTS_EXIT "$flipped_rc"

  run_go_test "SECOND_DOC" '^TestSecondDocRetire3162Waiver$' "$WORK/r6-seconddoc.log"
  neighbor_rc=$?
  info "go test ./handlers -run '^TestSecondDocRetire3162Waiver\$' exit=$neighbor_rc"
  [ "$neighbor_rc" = "0" ] || MODE_FAIL=1
  if ! gtg_verify_log "$WORK/r6-seconddoc.log.clean" "3171-r6-seconddoc"; then MODE_FAIL=1; fi
  emit SECOND_DOC_3162_EXIT "$neighbor_rc"

  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R7 — 既有零押档用例语义翻转（改名 + 未审核反例 + 批量混合车）
# ---------------------------------------------------------------------------
row_r7() {
  ARTIFACT="$OUT_DIR/R7-legacy-tier-flip.txt"
  BODY="$WORK/r7.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3171 R7：deposit_tiers_2321_test.go 零押档改名 + 未审核反例 + 混合车"

  local rc1 rc2 log
  run_go_test "TIER" '^TestDepositTiers_2321_(Single|BatchMixed)$' "$WORK/r7.log"
  rc1=$?
  info "go test ./handlers -run '^TestDepositTiers_2321_(Single|BatchMixed)\$' exit=$rc1"
  [ "$rc1" = "0" ] || MODE_FAIL=1
  log="$WORK/r7.log.clean"
  if ! gtg_verify_log "$log" "3171-r7"; then MODE_FAIL=1; fi

  local legacy
  legacy="$(grep -c 'zero deposit instrument ignores requirements' backend/handlers/deposit_tiers_2321_test.go 2>/dev/null || true)"
  case "$legacy" in ''|*[!0-9]*) legacy=-1 ;; esac
  local gone=0
  [ "$legacy" = "0" ] && gone=1
  check TIER2321_LEGACY_NAME_GONE 1 "$gone" || true
  emit TIER2321_LEGACY_NAME_GONE "$gone"

  row_tokens "$log" \
    TIER2321_ZERO_ELIGIBLE_HTTP:201 \
    TIER2321_ZERO_ELIGIBLE_TIER_IS_ZERO:1 \
    TIER2321_ZERO_ELIGIBLE_DEPOSIT_YUAN:0 \
    TIER2321_ZERO_UNVERIFIED_CODE:40301 \
    TIER2321_ZERO_UNVERIFIED_ORDERS:0 \
    TIER2321_BATCH_MIXED_HTTP:201
  return $MODE_FAIL
}

# --- 逐行执行 -----------------------------------------------------------------
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
  ARTIFACT=""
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
