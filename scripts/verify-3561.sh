#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3561.sh — evidence runner for #3561
#   证件照删除规则：在租禁止删除；按认证状态分档确认文案；删除即撤回申请/重置认证
#
# 用法：bash scripts/verify-3561.sh <r1|r2|r3|r4|r5|r6> [<row> ...]
#   r1 docs/evidence/3561/R1-rental-guard.txt
#   r2 docs/evidence/3561/R2-withdraw-reset.txt
#   r3 docs/evidence/3561/R3-delete-copy-block.txt
#   r4 docs/evidence/3561/R4-delete-outcome-sync.txt
#   r5 docs/evidence/3561/R5-docs.txt
#   r6 docs/evidence/3561/R6-regression-build-lint.txt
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
      echo "usage: bash scripts/verify-3561.sh <r1..r6> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3561.sh <r1..r6> [<row> ...]" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2
ISSUE=3561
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
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3561}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3561}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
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
  echo "# #3561 R1：在租/未归还拦截删除与清空绕过；GET /api/users/me 暴露 has_unreturned_rental"
  local log="$WORK/go-r1.log" rc
  go_env
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestIdPhotoDeleteGuard3561$' -v -count=1 -timeout 10m ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "verify-3561 r1" >> "$log" 2>&1; then
    rc=1
  fi
  printf 'GO_TEST_EXIT=%s\n' "$rc"
  grep -E '^(--- FAIL|    --- FAIL|FAIL|ok )' "$log" | head -30 || true
  if [ "$rc" != "0" ]; then
    tail -40 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in R1_RENTAL_HTTP R1_RENTAL_CODE R1_RENTAL_MSG R1_RENTAL_ZERO_CHANGE \
           R1_RENTAL_SIDES R1_ADMIN_RENTAL_BLOCKED R1_NON_RENTAL_ALLOWED \
           R1_PUT_CLEAR_BLOCKED R1_PUT_REPLACE_ALLOWED R1_ME_FLAG_TRUE R1_ME_FLAG_FALSE; do
    emit "$t" "$(token_of "$log" "$t" 0)"
  done
  emit R1_GO_TEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3561 R2：删除即撤回 pending 申请/重置认证/第二证件同事务作废"
  local log="$WORK/go-r2.log" rc
  go_env
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestIdPhotoDeleteWithdrawsPending3561$' -v -count=1 -timeout 10m ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "verify-3561 r2" >> "$log" 2>&1; then
    rc=1
  fi
  printf 'GO_TEST_EXIT=%s\n' "$rc"
  grep -E '^(--- FAIL|    --- FAIL|FAIL|ok )' "$log" | head -30 || true
  if [ "$rc" != "0" ]; then
    tail -40 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in R2_WITHDRAW_REGISTRATION R2_WITHDRAW_IDENTITY R2_PENDING_ZERO R2_DERIVED_NONE \
           R2_VERIFIED_RESET R2_ORDER_GATE_40310 R2_SECOND_DOC_CLEARED \
           R2_SECOND_DOC_PENDING_REJECTED R2_SECOND_DOC_FACE_KEPT R2_SECOND_DOC_STATUS_NONE; do
    emit "$t" "$(token_of "$log" "$t" 0)"
  done
  emit R2_GO_TEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3561 R3：移动端 H5+weapp 在租拦截提示与按状态分档删除确认文案（真实 render/fireEvent）"
  local node_bin log="$WORK/r3.log" clean="$WORK/r3.clean.log" rc token
  node_bin="$(pick_node22)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  if ! ensure_mobile_deps; then
    echo "ERROR: frontend-mobile deps missing (node_modules)" >&2
    return 2
  fi
  local node_dir
  node_dir="$(dirname "$node_bin")"
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" heavy "$node_bin" ./node_modules/.bin/vitest run --config vitest.config.js \
      -t 'R3 rental block' scripts/page-smoke/id-photo-delete-3561.test.jsx
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$clean"
  grep -E '^(R3_[A-Z0-9_]+=|Tests |Test Files |not ok|FAIL)' "$clean" | tail -50 || true
  if [ "$rc" != "0" ]; then
    echo "VITEST_EXIT=$rc"
    tail -40 "$clean" | sed 's/^/# vitest: /'
  fi
  for token in R3_RENTAL_BLOCK_H5 R3_RENTAL_BLOCK_WEAPP R3_RENTAL_NO_CONFIRM \
               R3_RENTAL_NO_DELETE R3_RENTAL_MSG_EXACT R3_VERIFIED_COPY \
               R3_UNVERIFIED_COPY R3_OTHER_APPROVED_COPY R3_OTHER_PENDING_COPY \
               R3_WEAPP_COPY_PARITY; do
    emit "$token" "$(token_of "$clean" "$token" 0)"
  done
  emit R3_VITEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3561 R4：删除取消/失败零副作用、409 文案展示、成功刷新 /users/me 同步认证/审核状态（真实 render/fireEvent）"
  local node_bin log="$WORK/r4.log" clean="$WORK/r4.clean.log" rc token
  node_bin="$(pick_node22)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  if ! ensure_mobile_deps; then
    echo "ERROR: frontend-mobile deps missing (node_modules)" >&2
    return 2
  fi
  local node_dir
  node_dir="$(dirname "$node_bin")"
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" heavy "$node_bin" ./node_modules/.bin/vitest run --config vitest.config.js \
      -t 'R4 delete outcome sync' scripts/page-smoke/id-photo-delete-3561.test.jsx
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$clean"
  grep -E '^(R4_[A-Z0-9_]+=|Tests |Test Files |not ok|FAIL)' "$clean" | tail -50 || true
  if [ "$rc" != "0" ]; then
    echo "VITEST_EXIT=$rc"
    tail -40 "$clean" | sed 's/^/# vitest: /'
  fi
  for token in R4_CANCEL_NO_DELETE R4_CANCEL_PHOTO_KEPT R4_FAIL_KEEP_PREVIEW \
               R4_FAIL_STATE_UNCHANGED R4_BACKEND_409_MSG R4_SUCCESS_REFRESH_ME \
               R4_VERIFIED_UI_RESET R4_SECOND_DOC_UI_RESET R4_WEAPP_FAIL_KEEP_PREVIEW; do
    emit "$token" "$(token_of "$clean" "$token" 0)"
  done
  emit R4_VITEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3561 R5：核心/用例文档同步（ui/api/cases/features 新文案、字段、状态集与撤回口径）"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md" feat="docs/spec/features.md"
  has_all() {
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -Fq -- "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
    done
    printf '1'
  }
  local ui_ok api_ok cases_ok feat_ok trace_ok
  ui_ok="$(has_all "$ui" '您有乐器未归还，不允许删除' '删除后您将无法租赁乐器，确认吧？' '删除后您提交的身份证认证申请将自动作废，是否确认？' '删除后您提交的第二证件认证申请将自动作废，是否确认？' 'has_unreturned_rental')"
  api_ok="$(has_all "$api" 'in_lease' 'returning' 'expired' '40900' '您有乐器未归还，不允许删除' 'has_unreturned_rental' 'second_doc' '同一事务')"
  cases_ok="$(has_all "$cases" '#3561' '您有乐器未归还，不允许删除' '删除后您将无法租赁乐器，确认吧？' '删除后您提交的身份证认证申请将自动作废，是否确认？' '删除后您提交的第二证件认证申请将自动作废，是否确认？' 'second_doc' '刷新')"
  feat_ok="$(has_all "$feat" '#3561' 'in_lease' 'returning' 'expired' '40900' '您有乐器未归还，不允许删除')"
  trace_ok="$(has_all "$ui" '历史 #3160 文案（已由 #3561 分档替换）' '删除后需重新上传并重新审核，确定删除该证件照？')"
  emit R5_DOC_UI "$ui_ok"
  emit R5_DOC_API "$api_ok"
  emit R5_DOC_CASES "$cases_ok"
  emit R5_DOC_FEATURES "$feat_ok"
  emit R5_UI_LEGACY_3160_TRACE "$trace_ok"
  verify_lib_finish "$ISSUE"
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3561 R6：Go build/定向测试、移动 ESLint、H5/weapp 构建+原生 HTML 探针、既有证件照 page-smoke 回归"
  local node_bin node_dir
  node_bin="$(pick_node22)" || { echo "ERROR: node v22 not found" >&2; return 2; }
  node_dir="$(dirname "$node_bin")"
  ensure_mobile_deps || { echo "ERROR: frontend-mobile deps missing" >&2; return 2; }

  go_env
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/go-build.log" 2>&1
  local go_build_rc=$?
  printf 'GO_BUILD_EXIT=%s\n' "$go_build_rc"
  [ "$go_build_rc" = "0" ] || tail -20 "$WORK/go-build.log" | sed 's/^/# go-build: /'

  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -timeout 10m -run '^(TestIdPhotoDeleteGuard3561|TestIdPhotoDeleteWithdrawsPending3561|Test_ZZZ3517_TestUserIdPhotoReset3517|Test_ZZZ3517_TestAdminIdPhotoReset3517|Test_ZZZ3517_TestUpdateCurrentUserAndAdminUpdateIdPhotoReset3517|Test_ZZZ3517_TestDeriveIdVerifyStatusIdPhotoReset3517|TestIdentityRequeueOnUpload3166|TestIdentityRequeueDeleteAndAdmin3166|TestIdentityRequeuePutMe3166|TestIdentityRequeueClosure3166|TestFaceReviewSecondDoc3518|TestSecondDocResubmit3518|TestIdPhotoUploadPersistsAndDeletes|TestUploadIDPhoto_SecondDocTriggersReview|TestIdPhotoStaffViewAndIsolation|TestIdPhotoAdminUploadDelete|TestEnsureSecondDocBatch2305_Idempotent|TestSyncLocalUserAndRewards2305_CreatesSecondDocBatch|TestDeleteIdPhotoOther2305_ClearsAndRejectsBatch)$' ) > "$WORK/go-tests.log" 2>&1
  local go_tests_rc=$?
  if ! gtg_verify_log "$WORK/go-tests.log" "verify-3561 r6 go tests" >> "$WORK/go-tests.log" 2>&1; then
    go_tests_rc=1
  fi
  printf 'GO_TESTS_EXIT=%s\n' "$go_tests_rc"
  [ "$go_tests_rc" = "0" ] || tail -40 "$WORK/go-tests.log" | sed 's/^/# go-tests: /'

  local eslint_undef=999 eslint_rc=2
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" heavy ./node_modules/.bin/eslint \
      src/utils/idPhotoDeleteRule.js \
      src/components/IdPhotoUploader.jsx \
      src/pages-weapp/profile/edit/EditProfile.jsx --format json
  ) > "$WORK/mobile-eslint.json" 2> "$WORK/mobile-eslint.err"
  eslint_rc=$?
  if [ -s "$WORK/mobile-eslint.json" ]; then
    eslint_undef="$("$node_bin" -e 'const fs=require("fs"); try { const r=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); let n=0; for (const f of r) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++; process.stdout.write(String(n)); } catch(e) { process.stdout.write("999"); }' "$WORK/mobile-eslint.json")"
  else
    cat "$WORK/mobile-eslint.err" | sed 's/^/# eslint: /'
  fi
  [ -n "$eslint_undef" ] || eslint_undef=999
  printf 'ESLINT_UNDEF=%s ESLINT_EXIT=%s\n' "$eslint_undef" "$eslint_rc"

  local h5_rc=2 weapp_rc=2 raw_count=999
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" NODE_OPTIONS="--max-old-space-size=2048" heavy npm run build:h5
  ) > "$WORK/mobile-h5.log" 2>&1
  h5_rc=$?
  printf 'H5_BUILD_EXIT=%s\n' "$h5_rc"
  [ "$h5_rc" = "0" ] || tail -20 "$WORK/mobile-h5.log" | sed 's/^/# mobile-h5: /'

  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" NODE_OPTIONS="--max-old-space-size=2048" heavy npm run build:weapp
  ) > "$WORK/mobile-weapp.log" 2>&1
  weapp_rc=$?
  printf 'WEAPP_BUILD_EXIT=%s\n' "$weapp_rc"
  [ "$weapp_rc" = "0" ] || tail -20 "$WORK/mobile-weapp.log" | sed 's/^/# mobile-weapp: /'
  if [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
    raw_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  fi
  printf 'WEAPP_RAW_HTML_COUNT=%s\n' "$raw_count"

  local existing_mobile_rc=2
  (
    cd "$REPO/frontend-mobile" || exit 2
    PATH="$node_dir:$PATH" heavy "$node_bin" ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/id-photo-delete-3561.test.jsx \
      scripts/page-smoke/id-photo-flow-3160.test.jsx \
      scripts/page-smoke/id-photo-upload-3007.test.jsx \
      scripts/page-smoke/id-photo-face-cta-3531.test.jsx \
      scripts/page-smoke/second-doc-resubmit-3518.test.jsx
  ) > "$WORK/existing-mobile.log" 2>&1
  existing_mobile_rc=$?
  strip_ansi "$WORK/existing-mobile.log" > "$WORK/existing-mobile.clean.log"
  grep -E '^(Tests |Test Files |not ok|FAIL)' "$WORK/existing-mobile.clean.log" | tail -20 || true
  [ "$existing_mobile_rc" = "0" ] || tail -40 "$WORK/existing-mobile.clean.log" | sed 's/^/# existing-mobile: /'
  printf 'EXISTING_MOBILE_TESTS_EXIT=%s\n' "$existing_mobile_rc"

  emit R6_GO_BUILD_EXIT "$go_build_rc"
  emit R6_GO_TESTS_EXIT "$go_tests_rc"
  emit R6_ESLINT_UNDEF "$eslint_undef"
  emit R6_ESLINT_EXIT "$eslint_rc"
  emit R6_H5_BUILD_EXIT "$h5_rc"
  emit R6_WEAPP_BUILD_EXIT "$weapp_rc"
  emit R6_WEAPP_RAW_HTML_COUNT "$raw_count"
  emit R6_EXISTING_MOBILE_TESTS_EXIT "$existing_mobile_rc"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-rental-guard.txt" ;;
    r2) artifact="$OUT_DIR/R2-withdraw-reset.txt" ;;
    r3) artifact="$OUT_DIR/R3-delete-copy-block.txt" ;;
    r4) artifact="$OUT_DIR/R4-delete-outcome-sync.txt" ;;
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
