#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3518.sh — evidence runner for #3518
#   第二证件复审：最多最近核身素材、/users/me 第二证件状态、PC 弹窗与移动重提
#
# 用法：bash scripts/verify-3518.sh <r1|r2|r3|r4|r5|r6> [<row> ...]
#   r1 docs/evidence/3518/R1-face-review-second-doc.txt
#   r2 docs/evidence/3518/R2-second-doc-resubmit.txt
#   r3 docs/evidence/3518/R3-pc-modal-ui.txt
#   r4 docs/evidence/3518/R4-mobile-resubmit-ui.txt
#   r5 docs/evidence/3518/R5-docs.txt
#   r6 docs/evidence/3518/R6-regression-build-lint.txt
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-6]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3518.sh <r1..r6> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3518.sh <r1..r6> [<row> ...]" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2
ISSUE=3518
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"
# shellcheck source=scripts/go-test-guard.sh
. "$REPO/scripts/go-test-guard.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }
token_of() {
  local log="$1" name="$2" def="${3:-0}" val
  val="$(grep -hoE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$log" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s' "${val:-$def}"
}

pick_node22() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.23.5/bin/node" \
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" \
                   "$(ls -d "$HOME"/.nvm/versions/node/v22.*/bin/node 2>/dev/null | tail -1 || true)" \
                   "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

go_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3518}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3518}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

ensure_pc_deps() {
  [ -e "$REPO/frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-pc/node_modules" ] && [ ! -e "$REPO/frontend-pc/node_modules" ]; then
    ln -s "$main/frontend-pc/node_modules" "$REPO/frontend-pc/node_modules" 2>/dev/null || true
  fi
  [ -e "$REPO/frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js" ]
}

ensure_mobile_deps() {
  [ -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ] && [ ! -e "$REPO/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$REPO/frontend-mobile/node_modules" 2>/dev/null || true
  fi
  [ -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]
}

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3518 R1：second_doc 队列附带最近核身批次自拍照片/视频 + Review 快照留痕"
  local log="$WORK/go-r1.log" rc
  go_env
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestFaceReviewSecondDoc3518$' -v -count=1 -timeout 10m ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "verify-3518 r1" >> "$log" 2>&1; then
    rc=1
  fi
  printf 'GO_TEST_EXIT=%s\n' "$rc"
  grep -E '^(--- FAIL|    --- FAIL|FAIL|ok )' "$log" | head -30 || true
  if [ "$rc" != "0" ]; then
    tail -40 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in R1_LATEST_FACE_BATCH R1_LATEST_SELFIE_PHOTO R1_LATEST_SELFIE_VIDEO \
           R1_LATEST_SOURCE_TIME R1_NO_FACE_OMITTED R1_ID_PHOTOS_GROUPED \
           R1_SNAPSHOT_PHOTO_KEY R1_SNAPSHOT_FACE_REFS; do
    emit "$t" "$(token_of "$log" "$t" 0)"
  done
  emit R1_GO_TEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3518 R2：/users/me 第二证件状态/原因 + second_doc rejected 后重提行为"
  local log="$WORK/go-r2.log" rc
  go_env
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestSecondDocResubmit3518$' -v -count=1 -timeout 10m ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "verify-3518 r2" >> "$log" 2>&1; then
    rc=1
  fi
  printf 'GO_TEST_EXIT=%s\n' "$rc"
  grep -E '^(--- FAIL|    --- FAIL|FAIL|ok )' "$log" | head -30 || true
  if [ "$rc" != "0" ]; then
    tail -40 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in R2_ME_STATUS_REJECTED R2_ME_REJECT_REASON R2_ME_STATUS_PENDING \
           R2_ME_STATUS_APPROVED R2_ME_NO_OTHER_NONE R2_RESUBMIT_NEW_PENDING \
           R2_OLD_REJECTED_KEPT R2_FACE_VERIFIED_UNCHANGED \
           R2_ID_VERIFY_STATUS_UNCHANGED R2_HISTORY_TYPE_KEPT; do
    emit "$t" "$(token_of "$log" "$t" 0)"
  done
  emit R2_GO_TEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3518 R3：PC second_doc 通过弹窗真实 DOM（姓名/第二证件照/历史类型/最近核身照片视频/无 front-back）"
  local node_bin log="$WORK/r3.log" rc token
  node_bin="$(pick_node22)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  if ! ensure_pc_deps; then
    echo "ERROR: frontend-pc deps missing" >&2
    return 2
  fi
  ( cd "$REPO" && VERIFY_OUT="$WORK/r3.json" heavy "$node_bin" scripts/verify-3518.mjs ) > "$log" 2>&1
  rc=$?
  printf 'HARNESS_EXIT=%s\n' "$rc"
  grep -E '^(HARNESS_OK|HARNESS_ASSERT_OK|R3_[A-Z0-9_]+=|CHROMIUM_NOT_FOUND|HARNESS_FAILED)' "$log" | head -40 || true
  if [ "$rc" = "2" ] || grep -q 'CHROMIUM_NOT_FOUND' "$log"; then
    echo "ERROR: Chromium unavailable (exit 2)" >&2
    return 2
  fi
  if [ "$rc" != "0" ]; then
    tail -30 "$log" | sed 's/^/# node: /'
  fi
  for token in R3_USER_NAME_SHOWN R3_SECOND_PHOTO_SHOWN R3_HISTORY_TYPE_SHOWN \
               R3_HISTORY_TYPE_EMPTY_ABSENT R3_SOURCE_BATCH_SHOWN R3_SOURCE_TIME_SHOWN \
               R3_SELFIE_PHOTO_SHOWN R3_SELFIE_PHOTO_PREVIEW R3_SELFIE_VIDEO_CONTROLS \
               R3_NO_FACE_CAPTURE_NONE R3_NO_FRONT_BACK_LABELS R3_NO_TYPE_SELECT \
               R3_RENDER_ERRORS; do
    emit "$token" "$(token_of "$log" "$token" 0)"
  done
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3518 R4：移动端编辑资料第二证件驳回重提（H5 + weapp 真实 render/fireEvent）"
  local node_bin log="$WORK/r4.log" clean="$WORK/r4.clean.log" rc token
  node_bin="$(pick_node22)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  if ! ensure_mobile_deps; then
    echo "ERROR: frontend-mobile deps missing (node_modules)" >&2
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    heavy "$node_bin" ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/second-doc-resubmit-3518.test.jsx
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$clean"
  grep -E '^(R4_[A-Z0-9_]+=|Tests |Test Files |not ok|FAIL)' "$clean" | tail -50 || true
  if [ "$rc" != "0" ]; then
    echo "VITEST_EXIT=$rc"
    tail -40 "$clean" | sed 's/^/# vitest: /'
  fi
  for token in R4_H5_REJECTED_PANEL R4_H5_REJECT_REASON R4_H5_RESUBMIT_CTA \
               R4_H5_RESUBMIT_UPLOADS_OTHER R4_H5_PENDING_AFTER_SUBMIT \
               R4_H5_FACE_VERIFIED_KEPT R4_H5_NO_FACE_NAV \
               R4_WEAPP_RESUBMIT_CTA R4_WEAPP_CHOOSE_IMAGE R4_WEAPP_UPLOAD_OTHER \
               R4_WEAPP_PENDING_AFTER_SUBMIT R4_WEAPP_NO_FACE_NAV; do
    emit "$token" "$(token_of "$clean" "$token" 0)"
  done
  emit R4_VITEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3518 R5：核心/用例文档口径同步（api/ui/cases/features，保持无类型选择）"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md" feat="docs/spec/features.md"
  has_all() {
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -Fq -- "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
    done
    printf '1'
  }
  local api_face api_me ui_modal ui_resubmit cases_note features_ok no_type=1
  api_face="$(has_all "$api" 'latest_face_capture' 'second_doc_photo' 'latest_face_capture_batch_id' 'latest_face_capture_media_keys' 'selfie_urls')"
  api_me="$(has_all "$api" 'id_photo_other_status' 'id_photo_other_reject_reason' '`none`' '`pending`' '`approved`' '`rejected`' '`unverified`')"
  ui_modal="$(has_all "$ui" 'second-doc-face-capture' '最近核身/注册核身批次自拍照片与视频' '用户姓名' '无则「无」' '来源批次')"
  ui_resubmit="$(has_all "$ui" 'second-doc-resubmit' '重新提交第二证件照' '驳回原因：' '第二证件审核未通过' '无类型选择')"
  cases_note="$(has_all "$cases" '重新提交第二证件照' '驳回原因' 'second-doc-resubmit' '最近核身/注册核身批次自拍照片与视频' '无则「无」' '用户姓名')"
  features_ok="$(has_all "$feat" '第二证件复审体验（#3518）' '重新提交第二证件照' '无则「无」' '无类型选择')"
  for f in "$api" "$ui" "$cases" "$feat"; do
    grep -Fq -- '无类型选择' "$f" 2>/dev/null || no_type=0
    if grep -Fq -- '必须选择第二证件类型' "$f" 2>/dev/null || grep -Fq -- '证件类型必选' "$f" 2>/dev/null; then
      no_type=0
    fi
  done
  emit R5_API_LATEST_FACE "$api_face"
  emit R5_API_USERS_ME_STATUS "$api_me"
  emit R5_UI_MODAL_SECOND_DOC "$ui_modal"
  emit R5_UI_RESUBMIT "$ui_resubmit"
  emit R5_CASES_RESUBMIT_MODAL "$cases_note"
  emit R5_FEATURES "$features_ok"
  emit R5_NO_TYPE_SELECTION "$no_type"
  verify_lib_finish "$ISSUE"
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3518 R6：Go build、PC build+ESLint、移动 ESLint+H5/weapp build+探针、既有定向回归"
  local node_bin rc
  node_bin="$(pick_node22)" || { echo "ERROR: node v22 not found" >&2; return 2; }
  local node_dir
  node_dir="$(dirname "$node_bin")"
  ensure_pc_deps || { echo "ERROR: frontend-pc deps missing" >&2; return 2; }
  ensure_mobile_deps || { echo "ERROR: frontend-mobile deps missing" >&2; return 2; }

  go_env
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/go-build.log" 2>&1
  local go_build_rc=$?
  printf 'GO_BUILD_EXIT=%s\n' "$go_build_rc"
  [ "$go_build_rc" = "0" ] || tail -20 "$WORK/go-build.log" | sed 's/^/# go-build: /'

  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$WORK/pc-build.log" 2>&1
  local pc_build_rc=$?
  printf 'PC_BUILD_EXIT=%s\n' "$pc_build_rc"
  [ "$pc_build_rc" = "0" ] || tail -20 "$WORK/pc-build.log" | sed 's/^/# pc-build: /'

  local pc_undef=999 pc_eslint_rc=2
  (
    cd "$REPO/frontend-pc" || exit 2
    heavy "$node_bin" node_modules/eslint/bin/eslint.js src/components/FaceReviewModals.jsx --format json
  ) > "$WORK/pc-eslint.json" 2> "$WORK/pc-eslint.err"
  pc_eslint_rc=$?
  if [ -s "$WORK/pc-eslint.json" ]; then
    pc_undef="$("$node_bin" -e 'const fs=require("fs"); try { const r=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); let n=0; for (const f of r) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++; process.stdout.write(String(n)); } catch(e) { process.stdout.write("999"); }' "$WORK/pc-eslint.json")"
  else
    cat "$WORK/pc-eslint.err" | sed 's/^/# pc-eslint: /'
  fi
  [ -n "$pc_undef" ] || pc_undef=999
  printf 'PC_ESLINT_UNDEF=%s PC_ESLINT_EXIT=%s\n' "$pc_undef" "$pc_eslint_rc"

  local mobile_undef=999 mobile_eslint_rc=2
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" heavy ./node_modules/.bin/eslint \
      src/components/IdPhotoUploader.jsx src/pages-weapp/profile/edit/EditProfile.jsx --format json
  ) > "$WORK/mobile-eslint.json" 2> "$WORK/mobile-eslint.err"
  mobile_eslint_rc=$?
  if [ -s "$WORK/mobile-eslint.json" ]; then
    mobile_undef="$("$node_bin" -e 'const fs=require("fs"); try { const r=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); let n=0; for (const f of r) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++; process.stdout.write(String(n)); } catch(e) { process.stdout.write("999"); }' "$WORK/mobile-eslint.json")"
  else
    cat "$WORK/mobile-eslint.err" | sed 's/^/# mobile-eslint: /'
  fi
  [ -n "$mobile_undef" ] || mobile_undef=999
  printf 'MOBILE_ESLINT_UNDEF=%s MOBILE_ESLINT_EXIT=%s\n' "$mobile_undef" "$mobile_eslint_rc"

  local h5_rc=2 weapp_rc=2 raw_count=999
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" NODE_OPTIONS="--max-old-space-size=2048" heavy ./node_modules/.bin/taro build --type h5
  ) > "$WORK/mobile-h5.log" 2>&1
  h5_rc=$?
  printf 'MOBILE_H5_BUILD_EXIT=%s\n' "$h5_rc"
  [ "$h5_rc" = "0" ] || tail -20 "$WORK/mobile-h5.log" | sed 's/^/# mobile-h5: /'

  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" NODE_OPTIONS="--max-old-space-size=2048" heavy ./node_modules/.bin/taro build --type weapp
  ) > "$WORK/mobile-weapp.log" 2>&1
  weapp_rc=$?
  printf 'MOBILE_WEAPP_BUILD_EXIT=%s\n' "$weapp_rc"
  [ "$weapp_rc" = "0" ] || tail -20 "$WORK/mobile-weapp.log" | sed 's/^/# mobile-weapp: /'
  if [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
    raw_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  fi
  printf 'WEAPP_RAW_HTML_COUNT=%s\n' "$raw_count"

  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -timeout 10m -run '^(TestFaceReviewQueueKindPhotos3548|TestFaceReviewNotify3545_SecondDoc_Reject|TestFaceReviewNotify3545_SecondDoc_Approve|TestFaceReviewNotify3545_Registration_Approve|TestFaceReviewNotify3545_Registration_Reject|TestDeriveIdVerifyStatus_SecondDocKind_3314|TestLatestFaceBatchStatuses_3314|TestCheckIdentityForOrder_SecondDocPending_3314|TestFaceCaptureStatus_SecondDocOnly_3314|TestIdPhotoUploadPersistsAndDeletes|TestUploadIDPhoto_SecondDocTriggersReview|TestIdPhotoStaffViewAndIsolation|TestIdPhotoAdminUploadDelete|TestEnsureSecondDocBatch2305_Idempotent|TestSyncLocalUserAndRewards2305_CreatesSecondDocBatch|TestDeleteIdPhotoOther2305_ClearsAndRejectsBatch)$' ) > "$WORK/existing-go.log" 2>&1
  local existing_go_rc=$?
  if ! gtg_verify_log "$WORK/existing-go.log" "verify-3518 r6 existing" >> "$WORK/existing-go.log" 2>&1; then
    existing_go_rc=1
  fi
  printf 'EXISTING_GO_TESTS_EXIT=%s\n' "$existing_go_rc"
  [ "$existing_go_rc" = "0" ] || tail -40 "$WORK/existing-go.log" | sed 's/^/# existing-go: /'

  local existing_mobile_rc=2
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" heavy "$node_bin" ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/id-photo-flow-3160.test.jsx \
      scripts/page-smoke/id-photo-face-cta-3531.test.jsx \
      scripts/page-smoke/face-verify-ux-3486.test.jsx
  ) > "$WORK/existing-mobile.log" 2>&1
  existing_mobile_rc=$?
  strip_ansi "$WORK/existing-mobile.log" > "$WORK/existing-mobile.clean.log"
  grep -E '^(Tests |Test Files |not ok|FAIL)' "$WORK/existing-mobile.clean.log" | tail -20 || true
  [ "$existing_mobile_rc" = "0" ] || tail -40 "$WORK/existing-mobile.clean.log" | sed 's/^/# existing-mobile: /'
  printf 'EXISTING_MOBILE_TESTS_EXIT=%s\n' "$existing_mobile_rc"

  emit R6_GO_BUILD_EXIT "$go_build_rc"
  emit R6_PC_BUILD_EXIT "$pc_build_rc"
  emit R6_PC_ESLINT_UNDEF "$pc_undef"
  emit R6_PC_ESLINT_EXIT "$pc_eslint_rc"
  emit R6_MOBILE_ESLINT_UNDEF "$mobile_undef"
  emit R6_MOBILE_ESLINT_EXIT "$mobile_eslint_rc"
  emit R6_MOBILE_H5_BUILD_EXIT "$h5_rc"
  emit R6_MOBILE_WEAPP_BUILD_EXIT "$weapp_rc"
  emit R6_WEAPP_RAW_HTML_COUNT "$raw_count"
  emit R6_EXISTING_GO_TESTS_EXIT "$existing_go_rc"
  emit R6_EXISTING_MOBILE_TESTS_EXIT "$existing_mobile_rc"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-face-review-second-doc.txt" ;;
    r2) artifact="$OUT_DIR/R2-second-doc-resubmit.txt" ;;
    r3) artifact="$OUT_DIR/R3-pc-modal-ui.txt" ;;
    r4) artifact="$OUT_DIR/R4-mobile-resubmit-ui.txt" ;;
    r5) artifact="$OUT_DIR/R5-docs.txt" ;;
    r6) artifact="$OUT_DIR/R6-regression-build-lint.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
      r6) row_r6 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  if [ "$rc" = "2" ]; then
    rc_all=2
  elif [ "$rc" != "0" ] && [ "$rc_all" = "0" ]; then
    rc_all=1
  fi
done

exit "$rc_all"
