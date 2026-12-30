#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3836.sh — evidence runner for #3836
#   （证件照重传后必须重新人脸核身：取消 kind=identity 回流、旧批次截断、
#     审核 approve 兜底、历史 identity 清理、H5/weapp 渲染回归、文档同步）
#
# 用法：bash scripts/verify-3836.sh <r1|...|r7|all> [<row> ...]
#   r1  docs/evidence/3836/R1-reverify-state-machine.txt
#   r2  docs/evidence/3836/R2-review-guard.txt
#   r3  docs/evidence/3836/R3-legacy-cleanup-consistency.txt
#   r4  docs/evidence/3836/R4-h5-edit-render.txt
#   r5  docs/evidence/3836/R5-weapp-edit-render.txt
#   r6  docs/evidence/3836/R6-docs-sync.txt
#   r7  docs/evidence/3836/R7-build-regression.txt
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL；token 唯一来源是计划
# `## Evidence Contract`（source scripts/verify-lib.sh + verify_lib_finish 对账）。
# 重命令（go test/build、vitest）经 heavy-run.sh 走 host 锁；只跑 -run/-t 定向用例。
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
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7); shift ;;
    r[1-7]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3836.sh <r1..r7|all> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3836.sh <r1..r7|all> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3836
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR:MISSING_INFRA heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }
HEAVY_TIMEOUT="${OPENCODE_LOCK_TIMEOUT:-1800}"
NODE_TEST="${OPENCODE_NODE_TEST:-npx}"

heavy() {
  "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
}

node22() {
  if [ -s "$HOME/.nvm/nvm.sh" ]; then
    # shellcheck disable=SC1090
    source "$HOME/.nvm/nvm.sh"
    nvm use 22 >/dev/null 2>&1 || true
  fi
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
  local name="$1" file="$2" prefix="${3:-#3836}" value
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

emit_pick() { # <log> <name>...
  local log="$1" name
  shift
  for name in "$@"; do
    emit "$name" "$(pick "$name" "$log")"
  done
}

pick_plain() { # <name> <log>  (frontend vitest tokens have no prefix)
  local name="$1" file="$2" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9-]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9-]+" | head -n 1 | cut -d= -f2-)"
  printf '%s\n' "${value:--1}"
}

emit_pick_plain() { # <log> <name>...
  local log="$1" name
  shift
  for name in "$@"; do
    emit "$name" "$(pick_plain "$name" "$log")"
  done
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

run_vitest() { # <test-file> <pattern> <logfile>
  local file="$1" pattern="$2" log="$3"
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22
    if [ -n "$pattern" ]; then
      heavy "$NODE_TEST" vitest run --config vitest.config.js "scripts/page-smoke/$file" -t "$pattern"
    else
      heavy "$NODE_TEST" vitest run --config vitest.config.js "scripts/page-smoke/$file"
    fi
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E 'Test Files|Tests  |# (pass|fail)|passed|failed' "$log.clean" \
    | sed "s/^/# vitest /" | tee -a "$BODY" | tail -10 || true
  return $rc
}

case_common_headers() {
  info "FIX_REF=$(git rev-parse "${FIX_REF:-HEAD}")"
  info "$1"
}

# ---------------------------------------------------------------------------
# R1
# ---------------------------------------------------------------------------
row_r1() {
  ARTIFACT="$OUT_DIR/R1-reverify-state-machine.txt"
  BODY="$WORK/r1.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3836 R1：全部主证件变更入口无 identity 批次；重传 uploaded / 删除 none / 旧批次忽略 / 新采集审核恢复"

  local log="$WORK/r1.log" rc
  run_go_test "R1" '^TestIdentityReverify3836StateMachine$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentityReverify3836StateMachine\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    ALL_PATHS_NO_IDENTITY_BATCH REUPLOAD_STATUS_UPLOADED DELETE_STATUS_NONE \
    OLD_FACE_BATCH_IGNORED NEW_CAPTURE_PENDING_REVIEW \
    NEW_FACE_APPROVE_RESTORES_VERIFIED ORDER_GATE_NOT_REVIEWING
  emit R1_EXIT "$rc"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R2
# ---------------------------------------------------------------------------
row_r2() {
  ARTIFACT="$OUT_DIR/R2-review-guard.txt"
  BODY="$WORK/r2.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3836 R2：审核 approve 兜底（identity / 失效前 / 无素材拒绝，新采集有效批次通过）"

  local log="$WORK/r2.log" rc
  run_go_test "R2" '^TestIdentityReverify3836ReviewGuard$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentityReverify3836ReviewGuard\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    APPROVE_IDENTITY_BLOCKED APPROVE_IDENTITY_NOT_VERIFIED \
    APPROVE_IDENTITY_BATCH_STILL_PENDING APPROVE_PRE_INVALIDATION_BLOCKED \
    APPROVE_NO_MEDIA_BLOCKED APPROVE_NEW_FACE_ALLOWED
  emit R2_EXIT "$rc"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R3
# ---------------------------------------------------------------------------
row_r3() {
  ARTIFACT="$OUT_DIR/R3-legacy-cleanup-consistency.txt"
  BODY="$WORK/r3.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3836 R3：历史 identity 清理幂等 + 队列隐藏/不计数 + 批量派生/hasPending/status 同谓词"

  local log="$WORK/r3.log" rc
  run_go_test "R3" '^TestIdentityReverify3836LegacyCleanupConsistency$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentityReverify3836LegacyCleanupConsistency\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    LEGACY_IDENTITY_CLEANUP_REJECTED LEGACY_IDENTITY_CLEANUP_IDEMPOTENT \
    QUEUE_HIDES_IDENTITY QUEUE_TOTAL_EXCLUDES_IDENTITY \
    BULK_DERIVE_AFTER_INVALIDATION_UPLOADED HASPENDING_IGNORES_IDENTITY \
    STATUS_LATEST_BATCH_PRE_INVALIDATION_HIDDEN
  emit R3_EXIT "$rc"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R4
# ---------------------------------------------------------------------------
row_r4() {
  ARTIFACT="$OUT_DIR/R4-h5-edit-render.txt"
  BODY="$WORK/r4.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3836 R4：H5 编辑资料页重传后真实渲染（待完成人脸识别 + CTA + 失效提示，无待审核文案）"

  local log="$WORK/r4.log" rc
  run_vitest "identity-reverify-3836.test.jsx" "H5 identity reverify" "$log"
  rc=$?
  info "vitest identity-reverify-3836.test.jsx -t 'H5 identity reverify' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick_plain "$log.clean" \
    H5_REUPLOAD_UPLOADED_SHOWS_PENDING_FACE H5_REUPLOAD_NO_PENDING_REVIEW_COPY \
    H5_REUPLOAD_CTA_VISIBLE H5_REUPLOAD_CTA_NAVIGATES \
    H5_INVALIDATED_HINT_VISIBLE H5_RENDER_ERRORS
  emit R4_EXIT "$rc"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R5
# ---------------------------------------------------------------------------
row_r5() {
  ARTIFACT="$OUT_DIR/R5-weapp-edit-render.txt"
  BODY="$WORK/r5.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3836 R5：weapp 编辑资料页重传后真实渲染（待完成人脸识别 + CTA 跳转 + 失效提示，无待审核文案）"

  local log="$WORK/r5.log" rc
  run_vitest "identity-reverify-3836.test.jsx" "WEAPP identity reverify" "$log"
  rc=$?
  info "vitest identity-reverify-3836.test.jsx -t 'WEAPP identity reverify' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick_plain "$log.clean" \
    WEAPP_REUPLOAD_UPLOADED_SHOWS_PENDING_FACE WEAPP_REUPLOAD_NO_PENDING_REVIEW_COPY \
    WEAPP_REUPLOAD_CTA_VISIBLE WEAPP_REUPLOAD_CTA_NAVIGATES \
    WEAPP_INVALIDATED_HINT_VISIBLE WEAPP_RENDER_ERRORS
  emit R5_EXIT "$rc"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R6
# ---------------------------------------------------------------------------
has_all() { # <file> <pattern>...
  local file="$1"; shift
  local p
  for p in "$@"; do
    grep -qE -- "$p" "$file" || return 1
  done
  return 0
}

row_r6() {
  ARTIFACT="$OUT_DIR/R6-docs-sync.txt"
  BODY="$WORK/r6.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3836 R6：文档口径同步（cases / API / UI / features 新语义 + 旧 identity 回流措辞移除）"

  local v=0
  if has_all docs/cases/id-photos.md \
      '证件变更后重新人脸核身（#3836，取代 #3166 回流）' \
      '不再投递 `kind=identity`' \
      '重新完成人脸采集' \
      'WithdrawLegacyIdentityReviewBatches' \
      '409/40900'; then v=1; fi
  check DOC_CASES_REVERIFY 1 "$v" || true
  emit DOC_CASES_REVERIFY "$v"

  v=0
  if has_all docs/spec/api/api.md \
      'id_verify_status.*`kind=identity` 不参与派生' \
      'submitted_at` 晚于' \
      'id_verify_reject_reason.*kind=identity'; then
    if ! grep -qF '`kind=identity` 参与派生' docs/spec/api/api.md; then v=1; fi
  fi
  check DOC_API_STATUS_EXCLUDES_IDENTITY 1 "$v" || true
  emit DOC_API_STATUS_EXCLUDES_IDENTITY "$v"

  v=0
  if has_all docs/spec/api/api.md \
      '409/40900' \
      '未找到本次证件变更后新采集的人脸素材，禁止通过实名审核' \
      '该批次为证件复审批次，不包含人脸采集素材，请重新完成人脸识别后审核' \
      '证件已变更，该批次人脸素材已失效，请重新采集人脸后审核' \
      'WithdrawLegacyIdentityReviewBatches' \
      '历史 identity 过滤（#3836）'; then v=1; fi
  check DOC_API_REVIEW_GUARD 1 "$v" || true
  emit DOC_API_REVIEW_GUARD "$v"

  v=0
  if has_all docs/spec/ui/ui.md \
      '待完成人脸识别' \
      '发起人脸识别' \
      '#3836' \
      'identity_invalidated_at'; then
    if ! grep -qF '（#3166 回流）' docs/spec/ui/ui.md; then v=1; fi
  fi
  check DOC_UI_REUPLOAD_CTA 1 "$v" || true
  emit DOC_UI_REUPLOAD_CTA "$v"

  v=0
  if has_all docs/spec/features.md \
      '#3836' \
      '不再回流 `pending_review`' \
      '重新完成人脸采集' \
      '409/40900'; then v=1; fi
  check DOC_FEATURES_REUPLOAD_FACE 1 "$v" || true
  emit DOC_FEATURES_REUPLOAD_FACE "$v"

  v=1
  local f pat
  for f in docs/cases/id-photos.md docs/spec/api/api.md docs/spec/ui/ui.md docs/spec/features.md; do
    for pat in '回流条件' '幂等投递' '`kind=identity` 参与派生' '替换后按 #3166 回流' '若 `id_verify_status=pending_review`（#3166 回流）'; do
      if grep -qF -- "$pat" "$f"; then
        info "OLD_WORDING_LEFT $f :: $pat"
        v=0
      fi
    done
  done
  check DOC_OLD_IDENTITY_REQUEUE_REMOVED 1 "$v" || true
  emit DOC_OLD_IDENTITY_REQUEUE_REMOVED "$v"

  if [ "$MODE_FAIL" = "0" ]; then emit R6_EXIT 0; else emit R6_EXIT 1; fi
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R7
# ---------------------------------------------------------------------------
row_r7() {
  ARTIFACT="$OUT_DIR/R7-build-regression.txt"
  BODY="$WORK/r7.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3836 R7：后端 go build + 定向 handler 回归（翻转 #3166/#3517/#3161/#3561/face-review）+ 前端既有 smoke 回归"

  local blog="$WORK/r7.build.log" brc
  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$blog" 2>&1
  brc=$?
  info "cd backend && go build ./... exit=$brc"
  [ "$brc" = "0" ] || { tail -20 "$blog" | tee -a "$BODY"; MODE_FAIL=1; }
  emit GO3836_BUILD_EXIT "$brc"

  local log="$WORK/r7.go.log" grc
  local selector='^(TestIdentityRequeue.*3166|TestIdentityReverify3836StateMachine|TestIdentityReverify3836ReviewGuard|TestIdentityReverify3836LegacyCleanupConsistency|Test_ZZZ3517_.*|TestIdentity3161.*|TestIdPhotoDeleteGuard3561|TestIdPhotoDeleteWithdrawsPending3561|TestIdPhotoUploadPersistsAndDeletes|TestIdPhotoAdminUploadDelete|TestFaceReview_.*)$'
  run_go_test "R7" "$selector" "$log"
  grc=$?
  info "go test ./handlers -run '$selector' exit=$grc"
  [ "$grc" = "0" ] || MODE_FAIL=1
  emit GO3836_REGRESSION_EXIT "$grc"

  local flog="$WORK/r7.fe.log" frc
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22
    heavy "$NODE_TEST" vitest run --config vitest.config.js \
      scripts/page-smoke/identity-invalidation-3161.test.jsx \
      scripts/page-smoke/id-photo-face-cta-3531.test.jsx
  ) > "$flog" 2>&1
  frc=$?
  strip_ansi "$flog" > "$flog.clean"
  grep -E 'Test Files|Tests  |# (pass|fail)|passed|failed' "$flog.clean" \
    | sed "s/^/# vitest /" | tee -a "$BODY" | tail -10 || true
  info "vitest 既有 #3161/#3531 smoke 回归 exit=$frc"
  [ "$frc" = "0" ] || MODE_FAIL=1
  emit FE3836_REGRESSION_EXIT "$frc"

  if [ "$MODE_FAIL" = "0" ]; then emit R7_EXIT 0; else emit R7_EXIT 1; fi
  return $MODE_FAIL
}

# --- 逐行执行：先生成全部请求行产物，再统一对账 ---------------------------------
FAILED_ROWS=()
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
done

for row in "${ROWS[@]}"; do
  ARTIFACT="$OUT_DIR/$(case "$row" in
    r1) echo R1-reverify-state-machine.txt ;;
    r2) echo R2-review-guard.txt ;;
    r3) echo R3-legacy-cleanup-consistency.txt ;;
    r4) echo R4-h5-edit-render.txt ;;
    r5) echo R5-weapp-edit-render.txt ;;
    r6) echo R6-docs-sync.txt ;;
    r7) echo R7-build-regression.txt ;;
  esac)"
  FINISH_OUT="$(verify_lib_finish "$ISSUE" --dir "$OUT_DIR" 2>&1)"
  FINISH_RC=$?
  RESULT_LINE="$(printf '%s\n' "$FINISH_OUT" | grep -E '^RESULT: (PASS|FAIL)$' | tail -1)"
  [ -n "$RESULT_LINE" ] || RESULT_LINE="RESULT: FAIL"
  printf '%s\n' "$RESULT_LINE" >> "$ARTIFACT"
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$ARTIFACT"
  [ "$FINISH_RC" = "0" ] || exit "$FINISH_RC"
done

exit 0
