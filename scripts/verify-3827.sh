#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3827.sh — evidence runner for #3827
#   （实名认证审核完成后删除上传的照片/视频：文档先行、审核清理、任务重试与 GC、
#     前端 render、双端构建探针）
#
# 用法：bash scripts/verify-3827.sh <r1..r5|all> [<row> ...]
#   r1  docs/evidence/3827/R1-docs-first.txt
#   r2  docs/evidence/3827/R2-review-purge.txt
#   r3  docs/evidence/3827/R3-purge-service-gc.txt
#   r4  docs/evidence/3827/R4-edit-profile-render.txt
#   r5  docs/evidence/3827/R5-build-weapp-probe.txt
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL；token 唯一来源是计划
# `## Evidence Contract`（source scripts/verify-lib.sh + verify_lib_finish 对账）。
# 重命令（go test/build、vitest、build）经 heavy-run.sh 走 host 锁；只跑定向用例。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    all) ROWS+=(r1 r2 r3 r4 r5); shift ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3827.sh <r1..r5|all> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3827.sh <r1..r5|all> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3827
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
MODE_FAIL=0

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
  local name="$1" file="$2" prefix="${3:-#3827}" value
  value="$(grep -oE "${prefix} ${name}=[0-9-]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--1}"
}

emit_pick() { # <log> <name>...
  local log="$1" name
  shift
  for name in "$@"; do
    emit "$name" "$(pick "$name" "$log")"
  done
}

pick_plain() { # <name> <log>
  local name="$1" file="$2" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9-]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9-]+" | head -n 1 | cut -d= -f2-)"
  printf '%s\n' "${value:--1}"
}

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

run_go_test() { # <label> <pkg> <run-regex> <logfile>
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

run_vitest() { # <files...> <logfile>
  local log="${@: -1}"
  local files=("${@:1:$#-1}")
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22
    heavy "$NODE_TEST" vitest run --config vitest.config.js "${files[@]}"
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E 'Test Files|Tests  |# (pass|fail)|passed|failed' "$log.clean" \
    | sed 's/^/# vitest /' | tee -a "$BODY" | tail -10 || true
  return $rc
}

case_common_headers() {
  info "FIX_REF=$(git rev-parse "${FIX_REF:-HEAD}")"
  info "$1"
}

# ---------------------------------------------------------------------------
# R1 — docs-first anchors + no raw snapshot keys
# ---------------------------------------------------------------------------
row_r1() {
  ARTIFACT="$OUT_DIR/R1-docs-first.txt"
  BODY="$WORK/r1.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3827 R1：2027-01-03 文档锚点（cases/media_directory/API/UI/features）+ 旧全量删除口径消失 + 新审计无原始 key"

  local docs=(
    docs/cases/id-photos.md
    docs/topics/media/media_directory.md
    docs/spec/api/api.md
    docs/spec/ui/ui.md
    docs/spec/features.md
  )
  local f p anchors_ok=1 count=0
  for f in "${docs[@]}"; do
    if [ -f "$f" ]; then count=$((count + 1)); fi
    for p in '2027-01-03' 'identity_media_archives' 'identity_media_purge_tasks' 'media_archive' 'face_capture' '3 年' '#3836' '#3876' '#3887' '存量'; do
      if ! grep -qF -- "$p" "$f" 2>/dev/null; then
        anchors_ok=0
        info "MISSING_ANCHOR $f :: $p"
      fi
    done
  done
  local docs_ok_out=0
  [ "$anchors_ok" = "1" ] && [ "$count" = "5" ] && docs_ok_out=1 || docs_ok_out=0
  emit R1_DOCS_OK "$docs_ok_out"
  emit R1_DOCS_FILES "$count"
  check R1_DOCS_OK 1 "$docs_ok_out" || true
  check R1_DOCS_FILES 5 "$count" || true

  # Outdated "review deletes ID photos" wording must be gone from the 5 docs.
  local stale_ok=1
  local stale_patterns=(
    '审核完成后删除证件照'
    '清理 other + 保留 front'
    '同步清理保留的 `id_photo_front`'
    'second_doc`：仅 `id_photo_other`'
  )
  for p in "${stale_patterns[@]}"; do
    if grep -qF -- "$p" "${docs[@]}" 2>/dev/null; then
      stale_ok=0
      info "STALE_DELETE_WORDING $p"
    fi
  done
  # The immediate-deletion wording must only refer to face_capture/selfie, not ID photos.
  if grep -nE '身份证[^\n]{0,20}立即删除|第二证件照[^\n]{0,20}立即删除' "${docs[@]}" 2>/dev/null | grep -vE 'face_capture|自拍|不删除' | head -5 | tee -a "$BODY" | grep -q .; then
    stale_ok=0
    info "STALE_DELETE_WORDING id_photo"
  fi
  emit R1_STALE_DELETE_ABSENT "$stale_ok"
  check R1_STALE_DELETE_ABSENT 1 "$stale_ok" || true

  local raw_ok=1
  if grep -qE 'snapshot\["second_doc_photo"\]\s*=' backend/handlers/face_review.go 2>/dev/null; then
    raw_ok=0; info "RAW_SNAPSHOT_KEY second_doc_photo"
  fi
  if grep -qE 'snapshot\["latest_face_capture_media_keys"\]\s*=' backend/handlers/face_review.go 2>/dev/null; then
    raw_ok=0; info "RAW_SNAPSHOT_KEY latest_face_capture_media_keys"
  fi
  if ! grep -qE 'snapshot\["media_purge"\]' backend/handlers/face_review.go 2>/dev/null; then
    raw_ok=0; info "MISSING_MEDIA_PURGE_SNAPSHOT"
  fi
  if ! grep -qE 'snapshot\["media_archive"\]' backend/handlers/face_review.go 2>/dev/null; then
    raw_ok=0; info "MISSING_MEDIA_ARCHIVE_SNAPSHOT"
  fi
  if ! grep -qF 'delete_face_capture_after_review' backend/handlers/face_review.go 2>/dev/null; then
    raw_ok=0; info "MISSING_NEW_PURGE_POLICY"
  fi
  if ! grep -qF 'archive_after_invalidation' backend/handlers/face_review.go 2>/dev/null; then
    raw_ok=0; info "MISSING_ARCHIVE_POLICY"
  fi
  emit R1_RAW_KEY_ABSENT "$raw_ok"
  check R1_RAW_KEY_ABSENT 1 "$raw_ok" || true

  if [ "$MODE_FAIL" = "0" ]; then emit R1_EXIT 0; else emit R1_EXIT 1; fi
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R2 — handlers purge / audit / failure / isolation / derivation / guards
# ---------------------------------------------------------------------------
row_r2() {
  ARTIFACT="$OUT_DIR/R2-review-purge.txt"
  BODY="$WORK/r2.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3827 R2：审核完成即删（approve/reject × primary/second_doc）+ 审计摘要 + 失败重试 + 隔离 + 派生/门槛/重提 + #3836 guards"

  local blog="$WORK/r2.build.log" brc
  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$blog" 2>&1
  brc=$?
  info "cd backend && go build ./... exit=$brc"
  [ "$brc" = "0" ] || { tail -20 "$blog" | tee -a "$BODY"; MODE_FAIL=1; }

  local log="$WORK/r2.log" rc
  local selector='^(TestFaceReviewMediaPurge3827.*|TestIdentityMediaArchive3827.*|Test_ZZZ3517_TestDeriveIdVerifyStatusIdPhotoReset3517|TestFaceReviewSecondDoc3518|TestSecondDocResubmit3518|TestSecondDocType3562.*|TestSecondDocRetire3162Review|TestSecondDocInteraction3823|TestCheckIdentityForOrder.*|TestDepositWaiver3171.*|TestIdentityReverify3836.*|TestIdentityRequeueClosure3166|TestUploadIDPhoto_OtherRequiresFrontBack|TestIdPhotoUploadPersistsAndDeletes|TestDeriveIdVerifyStatus_SecondDocKind_3314|TestLatestFaceBatchStatuses_3314|TestFaceCaptureStatus_SecondDocOnly_3314|TestDeriveIdVerifyStatusAndReason_3486|TestGetCurrentUser_IdVerifyRejectReason_3486|TestFaceReviewEmptyPending3560|TestIdPhotoDeleteGuard3561|TestIdPhotoDeleteWithdrawsPending3561|TestFaceCapture.*|TestFaceReview_(Approve|Reject|Queue|UserBatches).*|TestFaceReview_3519_.*|TestFaceReviewHistory_3519_.*|TestFaceReviewNameCheck_.*|TestFaceReviewNotify3545_.*|TestFaceReviewRejectReason_.*_3547|TestFaceReviewSecondDoc3604_.*|TestFaceReviewSecondDocType3828_.*|TestFaceReview_SecondDoc_.*|TestFaceReview_Registration_.*|TestFaceSubmit.*3328|TestFaceResubmit.*3328|TestFaceApproveNoDuplicateSecondDoc3328|TestSecondDocBatchCoexistsWithFacePending3328|TestUploadSecondDocWhileFacePending3328|TestFaceReviewQueueKindPhotos3548)$'
  run_go_test "R2" ./handlers "$selector" "$log"
  rc=$?
  info "go test ./handlers -run '$selector' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  local handlers_pass=0
  if [ "$rc" = "0" ] && [ "$brc" = "0" ]; then handlers_pass=1; fi
  emit R2_HANDLERS_TESTS_PASS "$handlers_pass"
  check R2_HANDLERS_TESTS_PASS 1 "$handlers_pass" || true

  local r2_tokens=(
    R2_REVIEW_APPROVE_RETAINS_ID R2_REVIEW_REJECT_ARCHIVES_ID R2_REVIEW_PURGES_FACE_ONLY
    R2_DELETE_REPLACE_ARCHIVES_ID R2_CANCEL_ARCHIVES_ID R2_RE_VERIFY_3887_INVALIDATES
    R2_AUDIT_NO_RAW_KEY R2_FAILURE_RETRY_VISIBLE R2_ISOLATION_INTACT R2_LEGACY_COMPAT_OK
  )
  emit_pick "$log.clean" "${r2_tokens[@]}"
  local name
  for name in "${r2_tokens[@]}"; do
    check "$name" 1 "$(pick "$name" "$log.clean")" || true
  done

  if [ "$MODE_FAIL" = "0" ]; then emit R2_EXIT 0; else emit R2_EXIT 1; fi
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R3 — service retry/exhaustion + migration artifacts + GC regression
# ---------------------------------------------------------------------------
row_r3() {
  ARTIFACT="$OUT_DIR/R3-purge-service-gc.txt"
  BODY="$WORK/r3.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3827 R3：归档台账迁移 20270103001/模型登记 + 3 年到期清理/失败耗尽 + GC 归档/当前证件照/未审核/业务资产边界"

  local dlog="$WORK/r3.database.log" drc
  run_go_test "R3-db" ./database '^(TestIdentityMediaArchive3827.*|TestIdentityMediaPurge3827.*)$' "$dlog"
  drc=$?
  info "go test ./database -run '^(TestIdentityMediaArchive3827.*|TestIdentityMediaPurge3827.*)$' exit=$drc"
  [ "$drc" = "0" ] || MODE_FAIL=1

  local slog="$WORK/r3.services.log" src
  local svc_selector='^(TestIdentityMediaArchive3827.*|TestIdentityMediaPurge3827.*|TestMediaCleanup3780_IdentityPurgeBoundary)$'
  run_go_test "R3-svc" ./services "$svc_selector" "$slog"
  src=$?
  info "go test ./services -run '$svc_selector' exit=$src"
  [ "$src" = "0" ] || MODE_FAIL=1

  local service_pass=0
  if [ "$drc" = "0" ] && [ "$src" = "0" ]; then service_pass=1; fi
  emit R3_SERVICE_TESTS_PASS "$service_pass"
  check R3_SERVICE_TESTS_PASS 1 "$service_pass" || true
  emit_pick "$dlog.clean" R3_MIGRATION_OK R3_SCHEMA_VALIDATE_REGISTERED
  local r3_svc_tokens=(R3_ARCHIVE_EXPIRY_PURGED R3_ARCHIVE_RETRY_EXHAUST_ALERT R3_GC_ARCHIVE_KEEP R3_GC_UNREVIEWED_KEEP R3_GC_BUSINESS_INTACT)
  emit_pick "$slog.clean" "${r3_svc_tokens[@]}"
  local name
  for name in R3_MIGRATION_OK R3_SCHEMA_VALIDATE_REGISTERED; do
    check "$name" 1 "$(pick "$name" "$dlog.clean")" || true
  done
  for name in "${r3_svc_tokens[@]}"; do
    check "$name" 1 "$(pick "$name" "$slog.clean")" || true
  done

  if [ "$MODE_FAIL" = "0" ]; then emit R3_EXIT 0; else emit R3_EXIT 1; fi
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R4 — EditProfile real render + existing regressions + ESLint
# ---------------------------------------------------------------------------
row_r4() {
  ARTIFACT="$OUT_DIR/R4-edit-profile-render.txt"
  BODY="$WORK/r4.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3827 R4：编辑资料页 H5/weapp 真实 render（驳回无旧缩略图 + CTA；已认证绿卡 + 第二证件无前置重提）+ ESLint"

  local log="$WORK/r4.log" rc
  run_vitest "scripts/page-smoke/id-photo-purged-3827.test.jsx" "scripts/page-smoke/identity-media-retention-3827.test.jsx" "$log"
  rc=$?
  info "vitest id-photo-purged-3827 + identity-media-retention exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  local rlog="$WORK/r4.regression.log" rrc
  run_vitest "scripts/page-smoke/second-doc-resubmit-3518.test.jsx" "scripts/page-smoke/second-doc-type-3562.test.jsx" "scripts/page-smoke/second-doc-interaction-3823.test.jsx" "scripts/page-smoke/identity-reverify-3836.test.jsx" "$rlog"
  rrc=$?
  info "vitest second-doc-resubmit-3518 + second-doc-type-3562 + second-doc-interaction-3823 + identity-reverify-3836 exit=$rrc"
  [ "$rrc" = "0" ] || MODE_FAIL=1

  local render_pass=0
  if [ "$rc" = "0" ] && [ "$rrc" = "0" ]; then render_pass=1; fi
  emit R4_RENDER_TESTS_PASS "$render_pass"
  check R4_RENDER_TESTS_PASS 1 "$render_pass" || true

  local name
  for name in R4_REJECTED_RETAINED_NO_THUMB R4_REJECTED_CTA_VISIBLE R4_VERIFIED_RETAINED_GREEN R4_SECOND_DOC_VERIFIED_COMPAT R4_SECOND_DOC_REJECTED_RETAINED_NO_THUMB; do
    local val
    val="$(pick_plain "$name" "$log.clean")"
    emit "$name" "$val"
    check "$name" 1 "$val" || true
  done

  local elog="$WORK/r4.eslint.log" undef=0
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22
    heavy "$NODE_TEST" eslint --no-ignore src/pages-weapp/profile/edit/EditProfile.jsx
  ) > "$elog" 2>&1
  local erc=$?
  strip_ansi "$elog" > "$elog.clean"
  undef="$(grep -c 'no-undef' "$elog.clean" 2>/dev/null || true)"
  [ -n "$undef" ] || undef=0
  info "eslint EditProfile.jsx exit=$erc no-undef=$undef"
  emit R4_ESLINT_UNDEF "$undef"
  check R4_ESLINT_UNDEF 0 "$undef" || true
  # Bug 1 regression guard: a non-zero ESLint exit (e.g. no-unreachable) must fail R4,
  # not be masked by the no-undef count alone.
  if [ "$erc" != "0" ]; then
    info "ESLINT_EXIT_NONZERO $erc"
    MODE_FAIL=1
  fi

  if [ "$MODE_FAIL" = "0" ]; then emit R4_EXIT 0; else emit R4_EXIT 1; fi
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R5 — fresh weapp + H5 builds and wxml native-tag probe
# ---------------------------------------------------------------------------
row_r5() {
  ARTIFACT="$OUT_DIR/R5-build-weapp-probe.txt"
  BODY="$WORK/r5.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3827 R5：fresh weapp 构建 + wxml 原生 HTML 标签探针 + fresh H5 构建"

  rm -rf "$REPO/frontend-mobile/dist-weapp" "$REPO/frontend-mobile/dist-h5"
  local wlog="$WORK/r5.weapp.log" wrc
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22
    heavy npm run build:weapp
  ) > "$wlog" 2>&1
  wrc=$?
  info "frontend-mobile npm run build:weapp exit=$wrc"
  [ "$wrc" = "0" ] || { tail -20 "$wlog" | tee -a "$BODY"; MODE_FAIL=1; }
  emit R5_BUILD_WEAPP_EXIT "$wrc"
  check R5_BUILD_WEAPP_EXIT 0 "$wrc" || true

  local native_tags=0
  if [ ! -f "$REPO/frontend-mobile/dist-weapp/app.json" ]; then
    info "MISSING_APP_JSON"
    MODE_FAIL=1
    native_tags=99
  else
    local hits
    hits="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null \
      | grep -v '/base.wxml$' || true)"
    if [ -n "$hits" ]; then
      printf '%s\n' "$hits" | sed 's/^/# native-tag-probe /' | tee -a "$BODY"
      native_tags="$(printf '%s\n' "$hits" | wc -l | tr -d ' ')"
    fi
  fi
  emit R5_WXML_NATIVE_TAGS "$native_tags"
  check R5_WXML_NATIVE_TAGS 0 "$native_tags" || true

  local hlog="$WORK/r5.h5.log" hrc
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22
    heavy npm run build:h5
  ) > "$hlog" 2>&1
  hrc=$?
  info "frontend-mobile npm run build:h5 exit=$hrc"
  [ "$hrc" = "0" ] || { tail -20 "$hlog" | tee -a "$BODY"; MODE_FAIL=1; }
  emit R5_BUILD_H5_EXIT "$hrc"
  check R5_BUILD_H5_EXIT 0 "$hrc" || true

  if [ "$MODE_FAIL" = "0" ]; then emit R5_EXIT 0; else emit R5_EXIT 1; fi
  return $MODE_FAIL
}

# --- execute requested rows and reconcile against the Evidence Contract -----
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
      verify_lib_provenance "$ISSUE"
      cat "$BODY"
      printf 'RESULT: FAIL\n'
    } > "$ARTIFACT"
    echo "ERROR: $row 的机器断言未通过（见上方 MISMATCH 行）" >&2
    printf 'ARTIFACT:%s\n' "$ARTIFACT"
    exit 1
  fi
  {
    verify_lib_provenance "$ISSUE"
    cat "$BODY"
  } > "$ARTIFACT"
done

for row in "${ROWS[@]}"; do
  ARTIFACT="$OUT_DIR/$(case "$row" in
    r1) echo R1-docs-first.txt ;;
    r2) echo R2-review-purge.txt ;;
    r3) echo R3-purge-service-gc.txt ;;
    r4) echo R4-edit-profile-render.txt ;;
    r5) echo R5-build-weapp-probe.txt ;;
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
