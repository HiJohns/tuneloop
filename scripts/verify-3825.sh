#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3825.sh — evidence runner for #3825
#   第二证件审核前置门禁：第一证件未审核/未通过禁止审核第二证件；
#   PC 等待态无按钮 + 等待文案；小程序先实名引导；通过后与身份证正面对比。
#
# 用法：bash scripts/verify-3825.sh <r1|r2|r3|r4|r5> [row ...]
#   r1 docs/evidence/3825/R1-backend-gate.txt      Go 门禁 + 队列字段 + 既有 face-review/second_doc 回归
#   r2 docs/evidence/3825/R2-pc-dom.txt            PC 等待态/弹窗真实 DOM + #3603/#3604 harness 回归
#   r3 docs/evidence/3825/R3-mobile-render.txt     移动端 render/fireEvent + 全量 smoke + 既有第二证件测试
#   r4 docs/evidence/3825/R4-docs.txt              cases/api/ui 文档口径静态审计
#   r5 docs/evidence/3825/R5-build-lint.txt        PC/mobile ESLint + PC/H5/weapp 构建 + wxml 探针
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL（verify_lib_finish 对账合同 token）。
# 重命令经 heavy-run.sh --scope host（host 锁只覆盖单条命令）。
# Chromium / Node22 / PG 测试库缺失 → exit 2（基础设施失败，不得当 PASS）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3825.sh <r1|r2|r3|r4|r5> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3825.sh <r1|r2|r3|r4|r5> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2
ISSUE=3825
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3825}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3825}"
export GIN_MODE=release
BUILD_ROOT="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
mkdir -p "$BUILD_ROOT/tmp"
export TMPDIR="$BUILD_ROOT/tmp"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }

token_of() { # <file> <NAME> [default]
  local file="$1" name="$2" def="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$def}"
}

measure() { # <json> <TOKEN>
  python3 - "$1" "$2" <<'PY'
import json
import sys

path, name = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
value = (data.get('measurements') or {}).get(name)
print(value if isinstance(value, int) and not isinstance(value, bool) else '-')
PY
}

pick_node() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.23.5/bin/node" \
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

R1_TOKENS=(
  R1_TESTS_RAN
  R1_QUEUE_FALSE_NONE R1_QUEUE_FALSE_UPLOADED R1_QUEUE_FALSE_PENDING R1_QUEUE_FALSE_REJECTED
  R1_QUEUE_TRUE_VERIFIED R1_QUEUE_FRONT_PHOTO_OK
  R1_REVIEW_APPROVE_BLOCKED_409 R1_REVIEW_REJECT_BLOCKED_409
  R1_BLOCK_CODE_40902 R1_BLOCK_BATCH_PENDING R1_BLOCK_NO_SIDE_EFFECT
  R1_VERIFIED_APPROVE_OK R1_VERIFIED_REJECT_OK
  R1_COMBO_PRIMARY_APPROVE_OK R1_COMBO_FRONT_RETAINED R1_COMBO_BACK_PURGED
  R1_COMBO_QUEUE_FRONT_URL R1_COMBO_SECOND_APPROVE_OK R1_COMBO_FRONT_PURGED_AFTER_SECOND
  R1_COMBO_DELETE_SECOND_PURGES_FRONT R1_LEGACY_NO_FRONT_OMITTED
)

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3825 R1：第二证件审核前置门禁（第一证件 none/uploaded/pending_review/rejected/verified × approve/reject）+ 队列字段 + 既有 face-review/second_doc 回归"
  local log="$WORK/go-r1.log" reglog="$WORK/go-r1-regression.log"
  local build_rc=0 test_rc=0 reg_rc=0 guard_rc=0 guard_reg_rc=0 token

  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
  build_rc=$?
  printf '# --- cd backend && go build ./... (exit=%s) ---\n' "$build_rc"
  tail -n 5 "$WORK/build.log" | sed 's/^/# build: /' || true

  ( cd "$REPO/backend" && heavy go test ./handlers -v -count=1 -timeout 15m \
      -run '^TestSecondDocFirstDocGate3825$' ) > "$log" 2>&1
  test_rc=$?
  if ! bash "$REPO/scripts/go-test-guard.sh" --log "$log" "verify-3825 r1" > "$WORK/guard.out" 2>&1; then
    guard_rc=1
  fi
  cat "$WORK/guard.out"
  grep -E '^(ok |FAIL|--- (PASS|FAIL): )' "$log" | tail -20 || true

  if [ "$test_rc" -ne 0 ] || [ "$guard_rc" -ne 0 ]; then
    tail -40 "$log" | sed 's/^/# go: /'
    for token in "${R1_TOKENS[@]}"; do emit "$token" "-"; done
  else
    for token in "${R1_TOKENS[@]}"; do emit "$token" "$(token_of "$log" "$token" 0)"; done
  fi
  emit R1_GO_BUILD_EXIT "$build_rc"
  emit R1_GO_TEST_EXIT "$test_rc"

  ( cd "$REPO/backend" && heavy go test ./handlers -v -count=1 -timeout 15m \
      -run '^(TestFaceReviewNotify3545_|TestFaceReviewSecondDoc3518$|TestSecondDocResubmit3518$|TestSecondDocType3562|TestFaceReviewSecondDoc3604_|TestFaceReviewSecondDocType3828_|TestFaceReviewMediaPurge3827|TestFaceReview_SecondDoc_|TestFaceReviewQueueKindPhotos3548$|TestFaceReviewEmptyPending3560$|TestFaceReviewNameCheck_SecondDocNoConfirm_3298$|TestSecondDocRetire3162Review$|TestIntroLetter_2057_ReviewerApprovesWithoutTypeOrLetter$)' ) > "$reglog" 2>&1
  reg_rc=$?
  if ! bash "$REPO/scripts/go-test-guard.sh" --log "$reglog" "verify-3825 r1 regression" > "$WORK/guard-reg.out" 2>&1; then
    guard_reg_rc=1
  fi
  cat "$WORK/guard-reg.out"
  grep -E '^(ok |FAIL)' "$reglog" | tail -10 || true
  if [ "$reg_rc" -ne 0 ] || [ "$guard_reg_rc" -ne 0 ]; then
    tail -40 "$reglog" | sed 's/^/# go-reg: /'
    emit R1_REGRESSION_FACE_REVIEW_EXIT 1
    emit R1_REGRESSION_3828 0
    emit R1_REGRESSION_3827 0
  else
    emit R1_REGRESSION_FACE_REVIEW_EXIT 0
    if grep -q -- '--- PASS: TestFaceReviewSecondDocType3828_NotifyMatrix' "$reglog"; then
      emit R1_REGRESSION_3828 1
    else
      emit R1_REGRESSION_3828 0
    fi
    if grep -q -- '--- PASS: TestFaceReviewMediaPurge3827PrimaryApprove' "$reglog" &&
       grep -q -- '--- PASS: TestFaceReviewMediaPurge3827SecondDocApprove' "$reglog" &&
       grep -q -- '--- PASS: TestFaceReviewMediaPurge3827SecondDocReject' "$reglog" &&
       grep -q -- '--- PASS: TestFaceReviewMediaPurge3827SecondDocSnapshotScope' "$reglog"; then
      emit R1_REGRESSION_3827 1
    else
      emit R1_REGRESSION_3827 0
    fi
  fi
  verify_lib_finish "$ISSUE"
}

R2_TOKENS=(
  R2_WAITING_NO_START_BUTTON R2_WAITING_COPY R2_VERIFIED_START_BUTTON
  R2_START_OPENS_REVIEW_MODAL R2_REVIEW_MODAL_DECISION_BUTTONS
  R2_APPROVE_COMPARE_FRONT R2_REJECT_COMPARE_FRONT R2_COMPARE_NO_BACK_OR_OTHER
  R2_VERIFIED_FRONT_IMAGE R2_NO_JS_ERRORS
)

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3825 R2：PC 队列等待态无开始审核按钮+等待文案、满足行开始审核→审核框（拒绝/通过）→驳回框、两框身份证正面对比、#3826 现行 node 回归 7 文件"
  local node_bin log="$WORK/r2.log" measure_file="$WORK/r2.json" rc token reg_files_count=0 reg_rc=0
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }

  VERIFY_OUT="$measure_file" heavy "$node_bin" scripts/verify-3825-pc.mjs > "$log" 2>&1
  rc=$?
  printf '# --- node scripts/verify-3825-pc.mjs (exit=%s) ---\n' "$rc"
  grep -E '^(HARNESS_OK|CHROMIUM_NOT_FOUND|HARNESS_FAILED)' "$log" || true
  if [ "$rc" = "2" ]; then
    echo "CHROMIUM_NOT_FOUND: chromium missing (infrastructure error, not PASS)"
    return 2
  fi
  if [ "$rc" -ne 0 ]; then
    tail -40 "$log" | sed 's/^/# dom: /'
    for token in "${R2_TOKENS[@]}"; do emit "$token" "-"; done
  else
    for token in "${R2_TOKENS[@]}"; do emit "$token" "$(measure "$measure_file" "$token")"; done
  fi
  emit R2_PC_DOM_EXIT "$rc"

  local reg_log="$WORK/r2-reg3826.log"
  local -a reg_files=(
    tests/faceReviewStart-3826.test.mjs
    tests/faceReviewKind.test.mjs
    tests/faceReviewCheck-3298.test.mjs
    tests/faceReviewCheck-3547.test.mjs
    tests/faceReviewSecondDoc-3604.test.mjs
    tests/faceReviewTarget-3603.test.mjs
    tests/faceReviewWiring-3298.test.mjs
  )
  local f
  for f in "${reg_files[@]}"; do
    [ -f "$REPO/frontend-pc/$f" ] && reg_files_count=$((reg_files_count + 1))
  done
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" --test "${reg_files[@]}" ) > "$reg_log" 2>&1
  reg_rc=$?
  tail -n 15 "$reg_log" | sed 's/^/# reg3826: /'
  emit R2_REGRESSION_3826_FILES "$reg_files_count"
  emit R2_REGRESSION_3826_EXIT "$reg_rc"
  verify_lib_finish "$ISSUE"
}

R3_TOKENS=(
  R3_GUIDANCE_NONE R3_GUIDANCE_UPLOADED R3_GUIDANCE_PENDING R3_GUIDANCE_REJECTED
  R3_WAITING_COPY R3_GUIDANCE_HIDDEN_VERIFIED R3_NO_JS_ERRORS
)

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3825 R3：移动端 EditProfile 第一证件未通过引导/等待文案（H5+weapp render/fireEvent）+ 既有第二证件测试 + 全量 smoke"
  local node_bin log="$WORK/r3.log" exist_log="$WORK/r3-existing.log" smoke_log="$WORK/r3-smoke.log"
  local target_rc=0 exist_rc=0 smoke_rc=0 token node_dir
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  node_dir="$(dirname "$node_bin")"

  ( cd "$REPO/frontend-mobile" && PATH="$node_dir:$PATH" heavy "$node_bin" ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/second-doc-first-doc-gate-3825.test.jsx ) > "$log" 2>&1
  target_rc=$?
  grep -E 'R3_(GUIDANCE|WAITING|NO_JS|WEAPP)|Test Files|Tests ' "$log" | tail -20 || true

  if [ "$target_rc" -ne 0 ]; then
    tail -40 "$log" | sed 's/^/# vitest: /'
    for token in "${R3_TOKENS[@]}"; do emit "$token" "-"; done
  else
    for token in "${R3_TOKENS[@]}"; do emit "$token" "$(token_of "$log" "$token" 0)"; done
  fi
  emit R3_TARGET_TEST_EXIT "$target_rc"

  ( cd "$REPO/frontend-mobile" && PATH="$node_dir:$PATH" heavy "$node_bin" ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/second-doc-type-3562.test.jsx \
      scripts/page-smoke/second-doc-resubmit-3518.test.jsx \
      scripts/page-smoke/second-doc-interaction-3823.test.jsx \
      scripts/page-smoke/second-doc-retired-3162.test.jsx ) > "$exist_log" 2>&1
  exist_rc=$?
  grep -E 'Test Files|Tests ' "$exist_log" | tail -4 || true
  emit R3_EXISTING_SECOND_DOC_TESTS_EXIT "$exist_rc"

  ( cd "$REPO/frontend-mobile" && PATH="$node_dir:$PATH" heavy "$node_bin" ./node_modules/.bin/vitest run --config vitest.config.js ) > "$smoke_log" 2>&1
  smoke_rc=$?
  grep -E 'Test Files|Tests ' "$smoke_log" | tail -4 || true
  # #3825 Rev 2 D12: 全量 smoke 必须真实 0 failed（#3765 基线漂移断言已在 D8 登记翻转，禁止 baseline-known-failure 放行）。
  emit R3_SMOKE_EXIT "$smoke_rc"
  verify_lib_finish "$ISSUE"
}

has_lit() { grep -Fq -- "$2" "$1" 2>/dev/null; }

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3825 R4：cases/api/ui 文档口径静态审计（第一证件前置、PC 等待文案、移动端引导、身份证正面对比、存量 pending）"
  local cases="docs/cases/id-photos.md" api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md"
  local v fn=0 rc=0

  v=0
  if has_lit "$cases" '#3825' && has_lit "$cases" '第一证件审核通过是第二证件审核的前置条件' && has_lit "$cases" 'deriveIdVerifyStatus'; then v=1; else fn=1; fi
  emit R4_CASES_PREREQ "$v"

  v=0
  if has_lit "$cases" '等待身份证照审核结果' && has_lit "$cases" '不渲染「开始审核」按钮' && has_lit "$cases" '开始审核'; then v=1; else fn=1; fi
  emit R4_CASES_PC_WAIT_COPY "$v"

  v=0
  if has_lit "$cases" '请先提交身份证照并完成实名认证' && has_lit "$cases" 'second-doc-first-id-hint'; then v=1; else fn=1; fi
  emit R4_CASES_MOBILE_GUIDANCE "$v"

  v=0
  if has_lit "$cases" '身份证正面' && has_lit "$cases" 'id_front_photo' && has_lit "$cases" '不比对反面或其他资料'; then v=1; else fn=1; fi
  emit R4_CASES_COMPARE_FRONT "$v"

  v=0
  if has_lit "$cases" '存量' && has_lit "$cases" '不自动驳回' && has_lit "$cases" 'pending'; then v=1; else fn=1; fi
  emit R4_CASES_LEGACY_PENDING "$v"

  v=0
  if has_lit "$cases" '保留' && has_lit "$cases" '第二证件审核完成' && has_lit "$cases" 'id_photo_front' && has_lit "$cases" '未返回身份证正面照片'; then v=1; else fn=1; fi
  emit R4_CASES_FRONT_RETENTION "$v"

  v=0
  if has_lit "$api" 'first_doc_approved' && has_lit "$api" 'id_front_photo' && has_lit "$api" 'deriveIdVerifyStatus'; then v=1; else fn=1; fi
  emit R4_API_QUEUE_FIELDS "$v"

  v=0
  if has_lit "$api" '40902' && has_lit "$api" 'first_doc_not_approved' && has_lit "$api" '请先完成身份证照审核后再审核第二证件'; then v=1; else fn=1; fi
  emit R4_API_REVIEW_GATE_409 "$v"

  v=0
  if has_lit "$api" '保留' && has_lit "$api" '第二证件审核完成' && has_lit "$api" 'id_photo_front' && has_lit "$api" 'side=other'; then v=1; else fn=1; fi
  emit R4_API_FRONT_RETENTION "$v"

  v=0
  if has_lit "$ui" 'second-doc-waiting-first-doc' && has_lit "$ui" '等待身份证照审核结果' && has_lit "$ui" '不渲染'; then v=1; else fn=1; fi
  emit R4_UI_QUEUE_WAIT "$v"

  v=0
  if has_lit "$ui" 'second-doc-compare' && has_lit "$ui" '身份证正面' && has_lit "$ui" '第二证件照' && has_lit "$ui" '未返回身份证正面照片' && has_lit "$ui" '真实'; then v=1; else fn=1; fi
  emit R4_UI_POPUP_COMPARE_FRONT "$v"

  v=0
  if has_lit "$ui" '请先提交身份证照并完成实名认证' && has_lit "$ui" 'second-doc-first-id-hint' && has_lit "$ui" '等待身份证照审核结果'; then v=1; else fn=1; fi
  emit R4_UI_MOBILE_GUIDANCE "$v"

  [ "$fn" -eq 0 ] || rc=1
  emit R4_DOC_AUDIT_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3825 R5：PC/mobile ESLint + PC vite build + mobile H5/weapp build + weapp wxml 原生 HTML 标签探针"
  local node_bin node_dir pc_eslint_rc=0 pc_build_rc=0 mobile_eslint_rc=0 h5_rc=0 weapp_rc=0
  local pc_errs=0 pc_index=0 raw_html=0
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; return 2; }
  node_dir="$(dirname "$node_bin")"
  local work="$WORK/r5"
  mkdir -p "$work"

  local eslint_json="$work/pc-eslint.json"
  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/eslint/bin/eslint.js \
      src/pages/admin/face-review/index.jsx src/components/FaceReviewModals.jsx \
      --format json ) > "$eslint_json" 2> "$work/pc-eslint.err"
  pc_eslint_rc=$?
  pc_errs="$(python3 - "$eslint_json" <<'PY'
import json
import sys
try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
print(sum(int(entry.get('errorCount', 0)) for entry in data))
PY
)"
  printf '# pc eslint exit=%s errors=%s\n' "$pc_eslint_rc" "$pc_errs"
  emit R5_PC_ESLINT_EXIT "$pc_eslint_rc"
  emit R5_PC_ESLINT_ERRORS "$pc_errs"

  ( cd "$REPO/frontend-pc" && heavy "$node_bin" node_modules/vite/bin/vite.js build ) > "$work/pc-build.log" 2>&1
  pc_build_rc=$?
  tail -n 5 "$work/pc-build.log" | sed 's/^/# pc-build: /'
  emit R5_PC_BUILD_EXIT "$pc_build_rc"
  [ -f "$REPO/frontend-pc/dist/index.html" ] && pc_index=1
  emit R5_PC_BUILD_INDEX "$pc_index"

  local mobile_log="$work/mobile-eslint.log"
  ( cd "$REPO/frontend-mobile" && heavy "$node_bin" node_modules/eslint/bin/eslint.js \
      --no-error-on-unmatched-pattern src/pages-weapp/profile/edit/EditProfile.jsx ) > "$mobile_log" 2>&1
  mobile_eslint_rc=$?
  tail -n 10 "$mobile_log" | sed 's/^/# mobile-eslint: /'
  emit R5_MOBILE_ESLINT_EXIT "$mobile_eslint_rc"

  ( cd "$REPO/frontend-mobile" && PATH="$node_dir:$PATH" heavy npm run build ) > "$work/h5-build.log" 2>&1
  h5_rc=$?
  tail -n 5 "$work/h5-build.log" | sed 's/^/# h5-build: /'
  emit R5_MOBILE_H5_BUILD_EXIT "$h5_rc"

  ( cd "$REPO/frontend-mobile" && PATH="$node_dir:$PATH" heavy npm run build:weapp ) > "$work/weapp-build.log" 2>&1
  weapp_rc=$?
  tail -n 8 "$work/weapp-build.log" | sed 's/^/# weapp-build: /'
  emit R5_WEAPP_BUILD_EXIT "$weapp_rc"

  if [ "$weapp_rc" -eq 0 ] && [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
    local raw_list="$work/wxml-raw.txt"
    ( cd "$REPO/frontend-mobile" && grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$' ) > "$raw_list" 2>/dev/null || true
    if [ ! -s "$raw_list" ]; then raw_html=1; else cat "$raw_list" | head -20 | sed 's/^/# raw-wxml: /'; fi
  fi
  emit R5_WEAPP_NO_RAW_HTML "$raw_html"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-backend-gate.txt" ;;
    r2) artifact="$OUT_DIR/R2-pc-dom.txt" ;;
    r3) artifact="$OUT_DIR/R3-mobile-render.txt" ;;
    r4) artifact="$OUT_DIR/R4-docs.txt" ;;
    r5) artifact="$OUT_DIR/R5-build-lint.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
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
