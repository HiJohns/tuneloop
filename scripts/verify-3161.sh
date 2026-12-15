#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3161.sh — evidence runner for #3161
#   （证件变更失效实名/免押资格 + 差额档第二证件门禁 + 前端资格前置 + 文档同步）
#
# 用法：bash scripts/verify-3161.sh <r1|...|r11> [<row> ...]
#   r1  docs/evidence/3161/R1-upload-invalidate.txt
#   r2  docs/evidence/3161/R2-order-after-change.txt
#   r3  docs/evidence/3161/R3-delete-invalidate.txt
#   r4  docs/evidence/3161/R4-second-doc-notify.txt
#   r5  docs/evidence/3161/R5-reduced-tier-gate.txt
#   r6  docs/evidence/3161/R6-creditpath-fixed.txt
#   r7  docs/evidence/3161/R7-full-tier-credit.txt
#   r8  docs/evidence/3161/R8-existing-order-exempt.txt
#   r9  docs/evidence/3161/R9-checkout-render.txt
#   r10 docs/evidence/3161/R10-verify-render.txt
#   r11 docs/evidence/3161/R11-docs.txt
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL；token 唯一来源是计划
# `## Evidence Contract`（source scripts/verify-lib.sh + verify_lib_finish 对账）。
# 重命令（go test / vitest）逐条经 heavy-run.sh 走 host 锁；只跑 -run 定向用例。
# 测试库由环境提供（POSTGRES_* / TUNELOOP_TEST_DB）；不可达即非 0（禁 skip）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-9]|r1[0-1]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3161.sh <r1..r11> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3161.sh <r1..r11> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3161
FM="frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR:MISSING_INFRA heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }
HEAVY_TIMEOUT="${OPENCODE_LOCK_TIMEOUT:-1800}"
VITEST_ENTRY="$FM/node_modules/vitest/vitest.mjs"
[ -f "$VITEST_ENTRY" ] || { echo "ERROR:MISSING_INFRA $VITEST_ENTRY missing" >&2; exit 2; }

heavy() {
  "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
}

test_db_env() {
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
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY=""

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
  echo "ERROR: provenance failed (FIX_REF=${FIX_REF:-HEAD})" >&2
  exit 2
fi

emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

info() { printf '# %s\n' "$*" | tee -a "$BODY"; }

strip_ansi() { sed -E $'s/\x1b\[[0-9;]*[A-Za-z]//g' "$1"; }

pick() { # <name> <log> [prefix]
  local name="$1" file="$2" prefix="${3:-#3161}" value
  value="$(grep -oE "${prefix} ${name}=[0-9-]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--1}"
}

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

run_vitest_file() { # <file> <logfile>
  local file="$1" log="$2" rc
  (
    cd "$REPO/$FM" || exit 2
    heavy node node_modules/vitest/vitest.mjs run --config vitest.config.js "$file"
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E 'Test Files|Tests  |✓ scripts|FAIL ' "$log.clean" | tee -a "$BODY" | head -20 || true
  return $rc
}

carry() { # <log> <name>...
  local log="$1" name value
  shift
  for name in "$@"; do
    value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9-]+" "$log" 2>/dev/null \
      | grep -oE "${name}=[0-9-]+" | head -n 1 | cut -d= -f2-)"
    if [ -z "$value" ]; then
      echo "MISSING_TOKEN:$name" >&2
      emit "$name" -1 || true
      MODE_FAIL=1
      continue
    fi
    emit "$name" "$value" || MODE_FAIL=1
  done
}

emit_pick() { # <log> <name>...
  local log="$1" name
  shift
  for name in "$@"; do
    emit "$name" "$(pick "$name" "$log")"
  done
}

case_common_headers() {
  info "FIX_REF=$(git rev-parse "${FIX_REF:-HEAD}")"
  info "$1"
}

count_call_sites() { # <func> — non-test invocation sites, excluding the func definition
  grep -rn "${1}(" backend/handlers --include='*.go' 2>/dev/null \
    | grep -v '_test\.go:' | grep -v "func ${1}(" | wc -l | tr -d ' '
}

# ---------------------------------------------------------------------------
# R1
# ---------------------------------------------------------------------------
row_r1() {
  ARTIFACT="$OUT_DIR/R1-upload-invalidate.txt"
  BODY="$WORK/r1.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3161 R1：第一证件替换/自助改键即失效 + 审计 + 消息 + 首次上传无副作用"

  local log="$WORK/r1.log" rc
  run_go_test "R1" '^TestIdentity3161R1UploadReplace$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentity3161R1UploadReplace\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    UPLOAD_REPLACE_VERIFIED UPLOAD_REPLACE_METHOD_NULL UPLOAD_REPLACE_AT_NULL \
    UPLOAD_REPLACE_AUDIT UPLOAD_REPLACE_PENDING_VOIDED UPLOAD_REPLACE_NOTIFY \
    UPLOAD_REPLACE_REASON UPLOAD_FIRST_NO_NOTIFY PUT_PHOTO_CHANGE_VERIFIED
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R2
# ---------------------------------------------------------------------------
row_r2() {
  ARTIFACT="$OUT_DIR/R2-order-after-change.txt"
  BODY="$WORK/r2.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3161 R2：换证后下单 40310/not_verified + GET /users/me 失效字段"

  local log="$WORK/r2.log" rc
  run_go_test "R2" '^TestIdentity3161R2OrderAfterChange$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentity3161R2OrderAfterChange\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    ORDER_AFTER_CHANGE_HTTP ORDER_AFTER_CHANGE_CODE ORDER_AFTER_CHANGE_NOT_VERIFIED \
    USERS_ME_NOT_VERIFIED USERS_ME_INVALIDATED_AT USERS_ME_INVALIDATION_REASON \
    USERS_ME_FIELD_ABSENT_VERIFIED
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R3
# ---------------------------------------------------------------------------
row_r3() {
  ARTIFACT="$OUT_DIR/R3-delete-invalidate.txt"
  BODY="$WORK/r3.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3161 R3：删除第一证件即失效（front/back）+ 无旧值负例"

  local log="$WORK/r3.log" rc
  run_go_test "R3" '^TestIdentity3161R3DeleteInvalidate$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentity3161R3DeleteInvalidate\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    DELETE_FRONT_VERIFIED DELETE_FRONT_AUDIT DELETE_FRONT_NOTIFY DELETE_FRONT_REASON \
    DELETE_MISSING_NO_NOTIFY DELETE_BACK_VERIFIED
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R4
# ---------------------------------------------------------------------------
row_r4() {
  ARTIFACT="$OUT_DIR/R4-second-doc-notify.txt"
  BODY="$WORK/r4.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3161 R4：第二证件替换/删除重置认证态并发消息；首次上传不发"

  local log="$WORK/r4.log" rc
  run_go_test "R4" '^TestIdentity3161R4SecondDocNotify$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentity3161R4SecondDocNotify\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    SECOND_DOC_REPLACE_VERIFIED SECOND_DOC_REPLACE_NOTIFY \
    SECOND_DOC_DELETE_VERIFIED SECOND_DOC_DELETE_NOTIFY SECOND_DOC_FIRST_NO_NOTIFY
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R5
# ---------------------------------------------------------------------------
row_r5() {
  ARTIFACT="$OUT_DIR/R5-reduced-tier-gate.txt"
  BODY="$WORK/r5.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3161 R5：reduced 档第二证件门禁（单件/批量/客户端 internal 不可绕过/顺序）"

  local log="$WORK/r5.log" rc
  run_go_test "R5" '^TestIdentity3161R5ReducedGate$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentity3161R5ReducedGate\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    REDUCED_NO_DOC_CODE REDUCED_NO_DOC_REASON REDUCED_NO_DOC_ORDERS \
    REDUCED_NO_DOC_WITH_GUARANTORS_CODE REDUCED_INTERNAL_SPOOF_CODE \
    REDUCED_BATCH_NO_DOC_CODE REDUCED_BATCH_NO_DOC_ORDERS \
    REDUCED_WITH_DOC_CODE REDUCED_DEPOSIT_YUAN REDUCED_GUARANTOR_LINKS \
    REDUCED_MISSING_GUARANTOR_CODE
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R6
# ---------------------------------------------------------------------------
row_r6() {
  ARTIFACT="$OUT_DIR/R6-creditpath-fixed.txt"
  BODY="$WORK/r6.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3161 R6：creditPath 服务端固定 payscore（单件+批量）+ 翻转 #3171 R5-②"

  local log="$WORK/r6.log" rc
  run_go_test "R6" '^(TestIdentity3161R6CreditPathFixed|TestDepositWaiver3171FullTierRegression)$' "$log"
  rc=$?
  info "go test ./handlers -run '^(TestIdentity3161R6CreditPathFixed|TestDepositWaiver3171FullTierRegression)\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" SINGLE_CREDITPATH_STORED_PAYSCORE BATCH_CREDITPATH_STORED_PAYSCORE

  local sites
  sites="$(grep -n 'creditPath = models.DepositCreditPathPayscore' backend/handlers/user_rental.go 2>/dev/null | wc -l | tr -d ' ')"
  check CREDITPATH_FORCE_SITES 2 "$sites" || true
  emit CREDITPATH_FORCE_SITES "$sites"

  local legacy_code legacy_orders
  legacy_code="$(pick REDUCED_INTERNAL_NO_SECOND_CODE "$log.clean" "#3171")"
  legacy_orders="$(pick REDUCED_INTERNAL_NO_SECOND_ORDERS "$log.clean" "#3171")"
  check LEGACY_R5_FLIPPED_CODE 40313 "$legacy_code" || true
  check LEGACY_R5_FLIPPED_ORDERS 0 "$legacy_orders" || true
  emit LEGACY_R5_FLIPPED_CODE "$legacy_code"
  emit LEGACY_R5_FLIPPED_ORDERS "$legacy_orders"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R7
# ---------------------------------------------------------------------------
row_r7() {
  ARTIFACT="$OUT_DIR/R7-full-tier-credit.txt"
  BODY="$WORK/r7.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3161 R7：full 档无第二证件放行 + credit_score=0 不影响本单门禁"

  local log="$WORK/r7.log" rc
  run_go_test "R7" '^TestIdentity3161R7FullTierCredit$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentity3161R7FullTierCredit\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    FULL_NO_DOC_CODE FULL_NO_DOC_DEPOSIT_YUAN \
    CRED_ZERO_REDUCED_WITH_DOC_CODE CRED_ZERO_REDUCED_NO_DOC_CODE
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R8
# ---------------------------------------------------------------------------
row_r8() {
  ARTIFACT="$OUT_DIR/R8-existing-order-exempt.txt"
  BODY="$WORK/r8.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3161 R8：既存订单豁免（换证后续期照常）+ 门禁调用点不扩张"

  local log="$WORK/r8.log" rc
  run_go_test "R8" '^TestIdentity3161R8ExistingOrderExempt$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentity3161R8ExistingOrderExempt\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    EXISTING_ORDER_ROW_UNCHANGED EXISTING_ORDER_RENEWAL_CODE EXISTING_ORDER_PAY_GATE_EXIT

  local id_sites second_sites
  id_sites="$(count_call_sites requireIdentityForOrder)"
  second_sites="$(count_call_sites requireSecondDocVerified)"
  check IDENTITY_GATE_CALL_SITES 2 "$id_sites" || true
  check SECOND_DOC_GATE_CALL_SITES 1 "$second_sites" || true
  emit IDENTITY_GATE_CALL_SITES "$id_sites"
  emit SECOND_DOC_GATE_CALL_SITES "$second_sites"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R9
# ---------------------------------------------------------------------------
row_r9() {
  ARTIFACT="$OUT_DIR/R9-checkout-render.txt"
  BODY="$WORK/r9.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3161 R9：结算页资格前置（H5 + weapp，单件 + 批量）"

  local log="$WORK/r9.log" rc
  run_vitest_file "scripts/page-smoke/identity-invalidation-3161.test.jsx" "$log"
  rc=$?
  info "vitest identity-invalidation-3161.test.jsx exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  carry "$log.clean" \
    CHECKOUT_ZERO_BLOCKED_H5 CHECKOUT_ZERO_BLOCKED_WEAPP CHECKOUT_ZERO_REASON \
    CHECKOUT_ZERO_ALLOWED_WITH_DOC CHECKOUT_REDUCED_HIDDEN_NO_DOC CHECKOUT_REDUCED_REASON \
    CHECKOUT_BATCH_ZERO_BLOCKED CHECKOUT_RENDER_FATAL

  local diff_count
  diff_count="$(git diff -U0 origin/develop -- "$FM/src/utils/depositWaiver.js" 2>/dev/null \
    | grep -c '^[+-].*REASON_COPY' || true)"
  diff_count="${diff_count:-0}"
  check WAIVER_REASON_COPY_DIFF 0 "$diff_count" || true
  emit WAIVER_REASON_COPY_DIFF "$diff_count"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R10
# ---------------------------------------------------------------------------
row_r10() {
  ARTIFACT="$OUT_DIR/R10-verify-render.txt"
  BODY="$WORK/r10.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3161 R10：核身页/编辑资料展示证件已变更提示（jsdom render）"

  local log="$WORK/r10.log" rc
  run_vitest_file "scripts/page-smoke/identity-invalidation-3161.test.jsx" "$log"
  rc=$?
  info "vitest identity-invalidation-3161.test.jsx exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  carry "$log.clean" \
    FACEVERIFY_INVALIDATED_BANNER FACEVERIFY_VERIFIED_NO_BANNER \
    EDITPROFILE_INVALIDATED_HINT VERIFY_RENDER_FATAL
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R11
# ---------------------------------------------------------------------------
has_all() { # <file> <pattern>...
  local file="$1"; shift
  local p
  for p in "$@"; do
    grep -qE -- "$p" "$file" || return 1
  done
  return 0
}

row_r11() {
  ARTIFACT="$OUT_DIR/R11-docs.txt"
  BODY="$WORK/r11.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3161 R11：三份核心文档口径同步（仅本单自有段）"

  local v
  v=0
  if has_all docs/spec/features.md '第二证件已审核' '≥2 担保人' '支付差额' 'deposit_credit_path.*payscore'; then v=1; fi
  check DOC_FEATURES_REDUCED_GATE 1 "$v" || true
  emit DOC_FEATURES_REDUCED_GATE "$v"

  v=0
  if has_all docs/spec/features.md '替换或删除会作废实名' 'face_verified=false' '既存订单不受影响'; then v=1; fi
  check DOC_FEATURES_INVALIDATE 1 "$v" || true
  emit DOC_FEATURES_INVALIDATE "$v"

  v=0
  if has_all docs/spec/api/api.md '40313' 'second_doc_not_verified' '仅 `reduced` 档|仅差额档'; then v=1; fi
  check DOC_API_40313 1 "$v" || true
  emit DOC_API_40313 "$v"

  v=0
  if has_all docs/spec/api/api.md 'identity_invalidated_at' 'identity_invalidation_reason'; then v=1; fi
  check DOC_API_USERS_ME_FIELDS 1 "$v" || true
  emit DOC_API_USERS_ME_FIELDS "$v"

  v=0
  if has_all docs/spec/ui/ui.md '第二证件已审核' '不展示差额拉杆' '差额押金需先完成第二证件认证'; then v=1; fi
  check DOC_UI_REDUCED_GATE 1 "$v" || true
  emit DOC_UI_REDUCED_GATE "$v"

  v=0
  if has_all docs/spec/ui/ui.md '证件信息已变更，请重新完成实名核身' '证件已变更，需重新完成实名核身'; then v=1; fi
  check DOC_UI_INVALIDATE_BANNER 1 "$v" || true
  emit DOC_UI_INVALIDATE_BANNER "$v"

  local zero_claims
  zero_claims="$(grep -cE '零押金档.*40313|zero 档.*40313|零押金门槛由本单改写' \
    docs/spec/features.md docs/spec/api/api.md docs/spec/ui/ui.md 2>/dev/null | awk -F: '{s+=$NF} END {print s+0}')"
  check DOC_NO_ZERO_CLAIM 0 "$zero_claims" || true
  emit DOC_NO_ZERO_CLAIM "$zero_claims"

  local free_40302
  if [ "$(grep -c '40302' docs/spec/features.md docs/spec/api/api.md docs/spec/ui/ui.md 2>/dev/null | awk -F: '{s+=$NF} END {print s+0}')" = "0" ]; then
    free_40302=1
  else
    free_40302=0
  fi
  check DOC_40302_FREE 1 "$free_40302" || true
  emit DOC_40302_FREE "$free_40302"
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
