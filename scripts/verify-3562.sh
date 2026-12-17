#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3562.sh — evidence runner for #3562
#   恢复第二证件类型选择：必选持久化、PC 审核展示、文档口径翻转
#
# 用法：bash scripts/verify-3562.sh <r1|r2|r3|r4|r5|r6> [<row> ...]
#   r1 docs/evidence/3562/R1-backend-type-persist.txt
#   r2 docs/evidence/3562/R2-backend-review-type.txt
#   r3 docs/evidence/3562/R3-mobile-type-ui.txt
#   r4 docs/evidence/3562/R4-pc-review-type-ui.txt
#   r5 docs/evidence/3562/R5-docs.txt
#   r6 docs/evidence/3562/R6-regression-build-lint.txt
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
      echo "usage: bash scripts/verify-3562.sh <r1..r6> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3562.sh <r1..r6> [<row> ...]" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2
ISSUE=3562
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
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3562}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3562}"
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
  echo "# #3562 R1：第二证件类型强制校验与持久化（上传/注册会话/注册完成 + 无类型负例）"
  local log="$WORK/go-r1.log" rc
  go_env
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestSecondDocType3562UploadAndRegistration$' -v -count=1 -timeout 10m ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "verify-3562 r1" >> "$log" 2>&1; then
    rc=1
  fi
  printf 'GO_TEST_EXIT=%s\n' "$rc"
  grep -E '^(--- FAIL|    --- FAIL|FAIL|ok )' "$log" | head -30 || true
  if [ "$rc" != "0" ]; then
    tail -40 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in R1_MISSING_TYPE_REJECTED R1_INVALID_TYPE_REJECTED R1_UPLOAD_TYPE_PERSISTED \
           R1_REPLACE_TYPE_UPDATED R1_FRONT_BACK_GATE_KEPT R1_SESSION_TYPE_PERSISTED \
           R1_REGISTER_DONE_TYPE_PERSISTED R1_INTRO_LETTER_STILL_RETIRED; do
    emit "$t" "$(token_of "$log" "$t" 0)"
  done
  emit R1_GO_TEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3562 R2：/users/me 类型读写/已认证锁 + 审核队列展示/快照/历史类型/历史空类型兼容"
  local log="$WORK/go-r2.log" rc
  go_env
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestSecondDocType3562UsersMeAndReview$' -v -count=1 -timeout 10m ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "verify-3562 r2" >> "$log" 2>&1; then
    rc=1
  fi
  printf 'GO_TEST_EXIT=%s\n' "$rc"
  grep -E '^(--- FAIL|    --- FAIL|FAIL|ok )' "$log" | head -30 || true
  if [ "$rc" != "0" ]; then
    tail -40 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in R2_USERS_ME_TYPE R2_PUT_TYPE_VALID R2_PUT_TYPE_INVALID_400 \
           R2_PUT_CLEAR_BLOCKED R2_PUT_VERIFIED_LOCKED R2_QUEUE_TYPE_SHOWN \
           R2_SNAPSHOT_TYPE_RECORDED R2_LEGACY_EMPTY_NOT_BLOCKED R2_HISTORY_TYPE; do
    emit "$t" "$(token_of "$log" "$t" 0)"
  done
  emit R2_GO_TEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3562 R3：移动端三入口类型 Picker 必选/预填/文件上传载荷/负例（vitest 真实 render/fireEvent）"
  local node_bin log="$WORK/r3.log" clean="$WORK/r3.clean.log" rc token
  node_bin="$(pick_node22)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  if ! ensure_mobile_deps; then
    echo "ERROR: frontend-mobile deps missing (node_modules)" >&2
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    heavy "$node_bin" ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/second-doc-type-3562.test.jsx \
      scripts/page-smoke/second-doc-retired-3162.test.jsx \
      scripts/page-smoke/second-doc-resubmit-3518.test.jsx
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$clean"
  grep -E '^(R3_[A-Z0-9_]+=|Tests |Test Files |not ok|FAIL)' "$clean" | tail -60 || true
  if [ "$rc" != "0" ]; then
    echo "VITEST_EXIT=$rc"
    tail -40 "$clean" | sed 's/^/# vitest: /'
  fi
  for token in R3_EDIT_TYPE_OPTIONS R3_EDIT_TYPE_PREFILLED R3_EDIT_PUT_TYPE_FIELD \
               R3_EDIT_NO_TYPE_SAVE_BLOCKED R3_EDIT_NO_TYPE_UPLOAD_BLOCKED \
               R3_REGISTER_TYPE_OPTIONS R3_REGISTER_NO_TYPE_BLOCKED R3_REGISTER_UPLOAD_HAS_TYPE \
               R3_PROFILE_TYPE_OPTIONS R3_PROFILE_NO_TYPE_BLOCKED R3_RESUBMIT_HAS_TYPE \
               R3_INTRO_CONTROL_ABSENT; do
    emit "$token" "$(token_of "$clean" "$token" 0)"
  done
  emit R3_VITEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3562 R4：PC 审核队列/通过弹窗/驳回弹窗/历史详情展示第二证件类型（真实 DOM）"
  local node_bin log="$WORK/r4.log" rc token
  node_bin="$(pick_node22)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  if ! ensure_pc_deps; then
    echo "ERROR: frontend-pc deps missing" >&2
    return 2
  fi
  ( cd "$REPO" && VERIFY_OUT="$WORK/r4.json" heavy "$node_bin" scripts/verify-3562.mjs ) > "$log" 2>&1
  rc=$?
  printf 'HARNESS_EXIT=%s\n' "$rc"
  grep -E '^(HARNESS_OK|HARNESS_ASSERT_OK|R4_[A-Z0-9_]+=|CHROMIUM_NOT_FOUND|HARNESS_FAILED)' "$log" | head -40 || true
  if [ "$rc" = "2" ] || grep -q 'CHROMIUM_NOT_FOUND' "$log"; then
    echo "ERROR: Chromium unavailable (exit 2)" >&2
    return 2
  fi
  if [ "$rc" != "0" ]; then
    tail -30 "$log" | sed 's/^/# node: /'
  fi
  for token in R4_QUEUE_TYPE_SHOWN R4_QUEUE_UNSET_SHOWN R4_REG_QUEUE_TYPE_DASH \
               R4_MODAL_TYPE_SHOWN R4_MODAL_UNSET_SHOWN R4_REJECT_MODAL_TYPE_SHOWN \
               R4_EMPTY_NOT_BLOCKED R4_HISTORY_TYPE_SHOWN R4_HISTORY_UNSET_SHOWN \
               R4_NO_TYPE_SELECT R4_RENDER_ERRORS; do
    emit "$token" "$(token_of "$log" "$token" 0)"
  done
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3562 R5：核心/用例文档口径同步（api/ui/features/id-photos/cases/user-management）"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" feat="docs/spec/features.md"
  local cases="docs/cases/id-photos.md" cases_md="docs/cases/cases.md" um="docs/cases/user-management.md"
  has_all() {
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -Fq -- "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
    done
    printf '1'
  }
  local api_type api_snap ui_picker ui_review feat_ok cases_ok cases_md_ok um_ok intro_ok=1 old_absent=1
  api_type="$(has_all "$api" 'second_doc_type 必填且需为 student/teacher/work/other' 'id_photo_other_type 需为 student/teacher/work/other' '40002' '介绍信 `intro_letter_url` 仍维持退役只读')"
  api_snap="$(has_all "$api" 'second_doc_type' 'second_doc_photo' '未指定（历史数据）' '审核请求字段忽略')"
  ui_picker="$(has_all "$ui" 'edit-second-doc-type-picker' 'register-second-doc-type-picker' 'profile-complete-second-doc-type-picker' '请先选择第二证件类型' '历史数据未指定类型，请选择')"
  ui_review="$(has_all "$ui" 'queue-second-doc-type' 'second-doc-history-type' 'second-doc-type-unset' '第二证件类型：{中文}（用户提交，只读）' '未指定（历史数据）')"
  feat_ok="$(has_all "$feat" '第二证件类型选择恢复（#3562' 'student | teacher | work | other' '无类型不可提交' '未指定（历史数据）' '介绍信与推荐信仍维持 #3162 退役')"
  cases_ok="$(has_all "$cases" '第二证件类型必选（#3562' 'student | teacher | work | other' '介绍信仍维持 #3162 退役' '未指定（历史数据）' 'queue-second-doc-type' 'second_doc_type' '40002')"
  cases_md_ok="$(has_all "$cases_md" '第二证件类型' 'id_photo_other_type' '请先选择第二证件类型' '40002' 'second_doc_type')"
  um_ok="$(has_all "$um" 'id_photo_other_type' '未指定（历史数据）' '不恢复类型编辑')"
  for f in "$api" "$ui" "$feat" "$cases" "$cases_md" "$um"; do
    if ! grep -Eq '介绍信.*(退役|不落库|不返回|只读)|intro_letter_url' "$f" 2>/dev/null; then intro_ok=0; fi
    if grep -Fq -e '第二证件只需上传证件照' -e '不再选择类型' -e '无需选择类型' \
         -e '无类型选择、无介绍信' -e '类型选择已删除' -e '类型已退役' \
         -e '类型与介绍信已退役' -e '不再校验类型' "$f" 2>/dev/null; then
      old_absent=0
    fi
  done
  emit R5_API_TYPE_REQUIRED "$api_type"
  emit R5_API_SNAPSHOT_TYPE "$api_snap"
  emit R5_UI_PICKER_REQUIRED "$ui_picker"
  emit R5_UI_REVIEW_TYPE "$ui_review"
  emit R5_FEATURES_RESTORED "$feat_ok"
  emit R5_CASES_RESTORED "$cases_ok"
  emit R5_CASES_MD_RESTORED "$cases_md_ok"
  emit R5_USER_MANAGEMENT_RESTORED "$um_ok"
  emit R5_INTRO_STILL_RETIRED "$intro_ok"
  emit R5_OLD_RETIRED_ABSENT "$old_absent"
  verify_lib_finish "$ISSUE"
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3562 R6：Go build、PC build+ESLint、移动 ESLint+H5/weapp build+探针、翻转后的 Go 测试与既有移动回归"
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
    heavy "$node_bin" node_modules/eslint/bin/eslint.js \
      src/components/FaceReviewModals.jsx \
      src/pages/admin/face-review/index.jsx \
      src/utils/faceReviewCheck.js --format json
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
      src/utils/secondDocType.js \
      src/pages-weapp/profile-complete/ProfileComplete.jsx \
      src/pages/Register.jsx \
      src/pages-weapp/profile/edit/EditProfile.jsx --format json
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
    PATH="$node_dir:$PATH" NODE_OPTIONS="--max-old-space-size=2048" heavy "$node_bin" ./node_modules/.bin/taro build --type h5
  ) > "$WORK/mobile-h5.log" 2>&1
  h5_rc=$?
  printf 'MOBILE_H5_BUILD_EXIT=%s\n' "$h5_rc"
  [ "$h5_rc" = "0" ] || tail -20 "$WORK/mobile-h5.log" | sed 's/^/# mobile-h5: /'

  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" NODE_OPTIONS="--max-old-space-size=2048" heavy "$node_bin" ./node_modules/.bin/taro build --type weapp
  ) > "$WORK/mobile-weapp.log" 2>&1
  weapp_rc=$?
  printf 'MOBILE_WEAPP_BUILD_EXIT=%s\n' "$weapp_rc"
  [ "$weapp_rc" = "0" ] || tail -20 "$WORK/mobile-weapp.log" | sed 's/^/# mobile-weapp: /'
  if [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
    raw_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  fi
  printf 'WEAPP_RAW_HTML_COUNT=%s\n' "$raw_count"

  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -timeout 10m -run '^(TestSecondDocType3562UploadAndRegistration|TestSecondDocType3562UsersMeAndReview|TestSecondDocRetire3162Upload|TestSecondDocRetire3162RegistrationSession|TestSecondDocRetire3162RegistrationDone|TestSecondDocRetire3162Review|TestSecondDocRetire3162Waiver|TestSecondDocRetire3162Letter|TestIntroLetter_2057_.*|TestRegistrationSecondDocType_Persisted|TestUpdateCurrentUser_SecondDocType_2435|TestSecondDocResubmit3518|TestFaceReviewSecondDoc3518|TestUploadIDPhoto_SecondDocTriggersReview|TestUploadSecondDocWhileFacePending3328)$' ) > "$WORK/flipped-go.log" 2>&1
  local flipped_go_rc=$?
  if ! gtg_verify_log "$WORK/flipped-go.log" "verify-3562 r6 flipped" >> "$WORK/flipped-go.log" 2>&1; then
    flipped_go_rc=1
  fi
  printf 'FLIPPED_GO_TESTS_EXIT=%s\n' "$flipped_go_rc"
  [ "$flipped_go_rc" = "0" ] || tail -40 "$WORK/flipped-go.log" | sed 's/^/# flipped-go: /'

  local existing_mobile_rc=2
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" heavy "$node_bin" ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/id-photo-flow-3160.test.jsx \
      scripts/page-smoke/id-photo-reset-3517.test.jsx \
      scripts/page-smoke/id-photo-face-cta-3531.test.jsx \
      scripts/page-smoke/edit-profile-did-show-3530.test.jsx \
      scripts/page-smoke/register-address-3313.test.jsx \
      scripts/page-smoke/register-region-3558.test.jsx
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
  emit R6_FLIPPED_GO_TESTS_EXIT "$flipped_go_rc"
  emit R6_EXISTING_MOBILE_TESTS_EXIT "$existing_mobile_rc"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-backend-type-persist.txt" ;;
    r2) artifact="$OUT_DIR/R2-backend-review-type.txt" ;;
    r3) artifact="$OUT_DIR/R3-mobile-type-ui.txt" ;;
    r4) artifact="$OUT_DIR/R4-pc-review-type-ui.txt" ;;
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
