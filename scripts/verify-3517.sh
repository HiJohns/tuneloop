#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3517.sh — evidence runner for #3517
#   证件照删除/替换后重置实名认证状态（认证非一次性）
#
# 用法：bash scripts/verify-3517.sh <r1|...|r8> [<row> ...]
#   r1 docs/evidence/3517/R1-user-reset.txt        用户侧替换/删除重置 + 第二证件安全
#   r2 docs/evidence/3517/R2-admin-reset.txt       管理员 POST/DELETE 重置认证态
#   r3 docs/evidence/3517/R3-put-reset.txt         PUT /users/me 与管理员 PUT 重置 + 同值 no-op
#   r4 docs/evidence/3517/R4-derive-status.txt     派生语义（不齐 none / 作废 reason 忽略 / 批量同源）
#   r5 docs/evidence/3517/R5-frontend-reset.txt    编辑资料页/核身入口真渲染回归
#   r6 docs/evidence/3517/R6-docs.txt              核心文档与用例文档口径同步
#   r7 docs/evidence/3517/R7-regression.txt        既有相关测试回归集合
#   r8 docs/evidence/3517/R8-build-lint.txt        后端编译 + 变更前端文件 ESLint
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL；token 唯一来源是计划
# `## Evidence Contract`（source scripts/verify-lib.sh + verify_lib_finish 对账）。
# 重命令（go test / go build / vitest / eslint）经 heavy-run.sh 走 host 锁；
# 只跑 -run 定向用例，不跑全量。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-8]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3517.sh <r1..r8> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3517.sh <r1..r8> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3517
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"

# Provenance dirty only counts tracked product files: regenerating artifacts
# under docs/evidence/<N>/ must not flip dirty to true.
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

strip_ansi() { sed -E $'s/\x1b\[[0-9;]*[A-Za-z]//g' "$1"; }

emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out"
}

info() { printf '# %s\n' "$*"; }

carry() { # <log> <name>...
  local log="$1" name value
  shift
  for name in "$@"; do
    value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9-]+" "$log" 2>/dev/null \
      | grep -oE "${name}=[0-9-]+" | head -n 1 | cut -d= -f2-)"
    if [ -z "$value" ]; then
      echo "MISSING_TOKEN:$name" >&2
      emit "$name" -1 || true
      continue
    fi
    emit "$name" "$value" || true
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
    | sed "s/^/# $label /" | tail -10
  return $rc
}

has_all() { # <file> <literal>...
  local file="$1"; shift
  local p
  for p in "$@"; do
    grep -Fq -- "$p" "$file" || return 1
  done
  return 0
}

write_artifact() { # <artifact-path> <body-file>
  local artifact="$1" body="$2" prov
  prov="$(verify_lib_provenance "$ISSUE")" || return 2
  {
    printf '%s\n' "$prov"
    cat "$body"
  } > "$artifact"
}

# ---------------------------------------------------------------------------
# R1
# ---------------------------------------------------------------------------
row_r1() {
  ARTIFACT="$OUT_DIR/R1-user-reset.txt"
  BODY="$WORK/r1.body"; : > "$BODY"
  MODE_FAIL=0
  info "R1：用户侧替换/删除 front/back、other 安全与认证前首次上传/替换删除"
  local log="$WORK/r1.log" rc
  run_go_test "R1" '^Test_ZZZ3517_TestUserIdPhotoReset3517$' "$log"
  rc=$?
  info "cd backend && go test ./handlers -run '^Test_ZZZ3517_TestUserIdPhotoReset3517\$' -count=1 -v exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  {
    cat "$BODY"
    carry "$log.clean" \
      U1_REPLACE_RESET U2_DELETE_NONE U3_OTHER_REPLACE_SAFE U4_OTHER_DELETE_SAFE \
      U5_PREAUTH_FIRST_UPLOAD U6_PREAUTH_REPLACE_DELETE
  } >> "$WORK/r1.out"
  mv "$WORK/r1.out" "$BODY"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R2
# ---------------------------------------------------------------------------
row_r2() {
  ARTIFACT="$OUT_DIR/R2-admin-reset.txt"
  BODY="$WORK/r2.body"; : > "$BODY"
  MODE_FAIL=0
  info "R2：管理员 POST/DELETE 证件照重置认证态 + other 安全"
  local log="$WORK/r2.log" rc
  run_go_test "R2" '^Test_ZZZ3517_TestAdminIdPhotoReset3517$' "$log"
  rc=$?
  info "cd backend && go test ./handlers -run '^Test_ZZZ3517_TestAdminIdPhotoReset3517\$' -count=1 -v exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  {
    cat "$BODY"
    carry "$log.clean" A1_ADMIN_UPLOAD_RESET A2_ADMIN_DELETE_NONE A3_ADMIN_OTHER_SAFE
  } >> "$WORK/r2.out"
  mv "$WORK/r2.out" "$BODY"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R3
# ---------------------------------------------------------------------------
row_r3() {
  ARTIFACT="$OUT_DIR/R3-put-reset.txt"
  BODY="$WORK/r3.body"; : > "$BODY"
  MODE_FAIL=0
  info "R3：PUT /api/users/me 与 PUT /api/admin/user-management/:id 重置 + 同值 no-op"
  local log="$WORK/r3.log" rc
  run_go_test "R3" '^Test_ZZZ3517_TestUpdateCurrentUserAndAdminUpdateIdPhotoReset3517$' "$log"
  rc=$?
  info "cd backend && go test ./handlers -run '^Test_ZZZ3517_TestUpdateCurrentUserAndAdminUpdateIdPhotoReset3517\$' -count=1 -v exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  {
    cat "$BODY"
    carry "$log.clean" \
      P1_PUT_REPLACE_RESET P2_PUT_SAME_KEEP P3_PUT_CLEAR_NONE P4_PUT_OTHER_SAFE \
      P5_ADMIN_PUT_RESET P6_ADMIN_PUT_SAME_KEEP
  } >> "$WORK/r3.out"
  mv "$WORK/r3.out" "$BODY"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R4
# ---------------------------------------------------------------------------
row_r4() {
  ARTIFACT="$OUT_DIR/R4-derive-status.txt"
  BODY="$WORK/r4.body"; : > "$BODY"
  MODE_FAIL=0
  info "R4：证件不齐 none、作废 reason 忽略、真实驳回保留、批量同源、/users/me 即时反映"
  local log="$WORK/r4.log" rc
  run_go_test "R4" '^Test_ZZZ3517_TestDeriveIdVerifyStatusIdPhotoReset3517$' "$log"
  rc=$?
  info "cd backend && go test ./handlers -run '^Test_ZZZ3517_TestDeriveIdVerifyStatusIdPhotoReset3517\$' -count=1 -v exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  {
    cat "$BODY"
    carry "$log.clean" \
      D1_INVALIDATED_IGNORED D2_MISSING_PAIR_NONE D3_BULK_SAME \
      D4_USERS_ME_REPLACE_PENDING D5_USERS_ME_DELETE_NONE D6_USERS_ME_REPLACE_UPLOADED
  } >> "$WORK/r4.out"
  mv "$WORK/r4.out" "$BODY"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R5
# ---------------------------------------------------------------------------
row_r5() {
  ARTIFACT="$OUT_DIR/R5-frontend-reset.txt"
  BODY="$WORK/r5.body"; : > "$BODY"
  MODE_FAIL=0
  info "R5：编辑资料页/核身入口渲染回归（weapp + H5 真 render/fireEvent）"
  if [ ! -f "$MOBILE_DIR/node_modules/vitest/vitest.mjs" ]; then
    echo "ERROR:MISSING_INFRA frontend-mobile/node_modules/vitest/vitest.mjs missing" >&2
    MODE_FAIL=1
  else
    local log="$WORK/r5.log" rc
    (
      cd "$MOBILE_DIR" || exit 2
      heavy node node_modules/vitest/vitest.mjs run --config vitest.config.js \
        scripts/page-smoke/id-photo-reset-3517.test.jsx -t 'id-photo-reset-3517'
    ) > "$log" 2>&1
    rc=$?
    strip_ansi "$log" > "$log.clean"
    grep -E '^(FE[1-6]_[A-Z0-9_]+|Tests  |Test Files  |FAIL)' "$log.clean" | tail -20 || true
    info "cd frontend-mobile && vitest run id-photo-reset-3517.test.jsx exit=$rc"
    [ "$rc" = "0" ] || MODE_FAIL=1
    {
      cat "$BODY"
      carry "$log.clean" \
        FE1_VERIFIED_CARD FE2_DELETE_FRONT_RESET FE3_REPLACE_PENDING_RESET \
        FE4_REPLACE_UPLOADED_CTA FE5_FACE_VERIFY_ENTRY FE6_OTHER_DELETE_REFRESH
    } >> "$WORK/r5.out"
    mv "$WORK/r5.out" "$BODY"
  fi
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R6
# ---------------------------------------------------------------------------
row_r6() {
  ARTIFACT="$OUT_DIR/R6-docs.txt"
  BODY="$WORK/r6.body"; : > "$BODY"
  MODE_FAIL=0
  info "R6：核心文档与用例文档同步（#3517 重置/派生/UI/入口一致）"
  local v

  v=0
  if has_all docs/cases/id-photos.md \
    '#3517' '证件照变更与认证重置' '证件已变更，请重新采集' '身份信息已变更，请重新采集' \
    'pending 保留' 'front/back 任一缺失' 'PUT /api/admin/user-management/:id'; then v=1; fi
  emit DOC_CASES_3517 "$v" | tee -a "$BODY"
  [ "$v" = "1" ] || MODE_FAIL=1

  v=0
  if has_all docs/spec/api/api.md \
    '#3517' "kind IS DISTINCT FROM 'second_doc'" '证件已变更，请重新采集' \
    '身份信息已变更，请重新采集' 'front/back 任一缺失' 'PUT /api/admin/user-management/:id'; then v=1; fi
  emit DOC_API_3517 "$v" | tee -a "$BODY"
  [ "$v" = "1" ] || MODE_FAIL=1

  v=0
  if has_all docs/spec/ui/ui.md \
    '#3517' '删除/替换证件照后的状态回退' '上传身份证正反面后开启实名认证' \
    '⏳ 实名认证待审核' '发起人脸识别' '第二证件' 'GET /api/users/me'; then v=1; fi
  emit DOC_UI_3517 "$v" | tee -a "$BODY"
  [ "$v" = "1" ] || MODE_FAIL=1

  v=0
  if has_all docs/spec/features.md \
    '#3517' '重置 `face_verified`' '证件不齐' 'pending_review' 'uploaded' \
    '所有入口一致' '同值重提交不误重置' '第二证件替换/删除'; then v=1; fi
  emit DOC_FEATURES_3517 "$v" | tee -a "$BODY"
  [ "$v" = "1" ] || MODE_FAIL=1

  v=0
  if has_all docs/spec/database/database.md \
    '#3517' "kind IS DISTINCT FROM 'second_doc'" '证件已变更，请重新采集' \
    '身份信息已变更，请重新采集' 'face_verified' 'pending 独立保留'; then v=1; fi
  emit DOC_DB_3517 "$v" | tee -a "$BODY"
  [ "$v" = "1" ] || MODE_FAIL=1
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R7
# ---------------------------------------------------------------------------
row_r7() {
  ARTIFACT="$OUT_DIR/R7-regression.txt"
  BODY="$WORK/r7.body"; : > "$BODY"
  MODE_FAIL=0
  info "R7：既有相关测试回归（#1789/#1807/#3161/#3166/#3314/#3328/#3486/#3491 + F4/F5）"
  local log="$WORK/r7.log" rc
  local selector='TestDeriveIdVerifyStatus|TestUpdateCurrentUser_SameValue_KeepsBatches|TestUpdateCurrentUser_IdentityChange_InvalidatesBatches|TestUploadIDPhoto_SecondDocTriggersReview|TestDeleteIdPhotoOther2305_ClearsAndRejectsBatch|TestFaceCapture_Status|TestFaceCaptureStatus_SecondDocOnly_3314|TestDeriveIdVerifyStatusAndReason_3486|TestIdentity3161|TestIdentityRequeue|TestFaceCaptureStatusAssets_3491|TestDeriveIdVerifyStatus_SecondDocKind_3314|TestLatestFaceBatchStatuses_3314|TestCheckIdentityForOrder_SecondDocPending_3314|TestUpdateShipping|TestIntegration_Scenario2_WarehouseProcess|TestShippingFlow_StaffToken|TestStaffFlow_UnauthenticatedDenied|TestReceiveFlow_StaffToken'
  run_go_test "R7" "$selector" "$log"
  rc=$?
  info "cd backend && go test ./handlers -run '<affected>' -count=1 exit=$rc"
  emit REGRESSION_EXIT "$rc" | tee -a "$BODY"
  [ "$rc" = "0" ] || MODE_FAIL=1
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R8
# ---------------------------------------------------------------------------
row_r8() {
  ARTIFACT="$OUT_DIR/R8-build-lint.txt"
  BODY="$WORK/r8.body"; : > "$BODY"
  MODE_FAIL=0
  info "R8：后端编译 + 变更前端文件 ESLint（no-undef=0）"
  local go_build_exit=2 eslint_exit=2 no_undef=999
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/go-build.log" 2>&1
  go_build_exit=$?
  if [ "$go_build_exit" -ne 0 ]; then
    tail -20 "$WORK/go-build.log" | sed 's/^/# go-build: /' | tee -a "$BODY"
    MODE_FAIL=1
  fi
  emit GO_BUILD_EXIT "$go_build_exit" | tee -a "$BODY"
  [ "$go_build_exit" = "0" ] || MODE_FAIL=1

  if [ ! -x "$MOBILE_DIR/node_modules/.bin/eslint" ]; then
    echo "ERROR:MISSING_INFRA frontend-mobile/node_modules/.bin/eslint missing" >&2
    eslint_exit=2
    no_undef=999
  else
    (
      cd "$MOBILE_DIR" || exit 2
      heavy ./node_modules/.bin/eslint src/pages-weapp/profile/edit/EditProfile.jsx -f json
    ) > "$WORK/eslint.json" 2> "$WORK/eslint.err"
    eslint_exit=$?
    if [ -s "$WORK/eslint.json" ]; then
      no_undef="$(node -e 'const fs=require("fs"); const raw=fs.readFileSync(process.argv[1],"utf8"); try { const r=JSON.parse(raw); let n=0; for (const f of r) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++; process.stdout.write(String(n)); } catch(e) { process.stdout.write("999"); }' "$WORK/eslint.json")"
    else
      cat "$WORK/eslint.err" | sed 's/^/# eslint: /' | tee -a "$BODY"
    fi
    [ -n "$no_undef" ] || no_undef=999
  fi
  info "cd backend && go build ./... exit=$go_build_exit; eslint no-undef=$no_undef exit=$eslint_exit"
  emit ESLINT_UNDEF "$no_undef" | tee -a "$BODY"
  emit ESLINT_EXIT "$eslint_exit" | tee -a "$BODY"
  [ "$eslint_exit" = "0" ] || MODE_FAIL=1
  [ "$no_undef" = "0" ] || MODE_FAIL=1
  return $MODE_FAIL
}

# --- 逐行执行：先生成产物，再统一对账 --------------------------------------
WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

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
      verify_lib_provenance "$ISSUE" || true
      [ -f "$BODY" ] && cat "$BODY"
      printf 'RESULT: FAIL\n'
    } > "$ARTIFACT"
    echo "ERROR: $row 的机器断言未通过（见上方输出）" >&2
    printf 'ARTIFACT:%s\n' "$ARTIFACT"
    exit 1
  fi
  write_artifact "$ARTIFACT" "$BODY" || exit 2
  FAILED_ROWS+=("$row")
done

for row in "${ROWS[@]}"; do
  ARTIFACT="$OUT_DIR/$(case "$row" in
    r1) echo R1-user-reset.txt ;;
    r2) echo R2-admin-reset.txt ;;
    r3) echo R3-put-reset.txt ;;
    r4) echo R4-derive-status.txt ;;
    r5) echo R5-frontend-reset.txt ;;
    r6) echo R6-docs.txt ;;
    r7) echo R7-regression.txt ;;
    r8) echo R8-build-lint.txt ;;
  esac)"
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
