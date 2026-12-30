#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3828.sh — evidence runner for #3828
#   第二证件审核通过/驳回通知与驳回原因按用户所选证件类型展示
#   （student→学生证 / teacher→教职工证 / work→工作证 / other→其他证件；
#   历史空/未知类型回退「第二证件」且不输出内部英文码）。
#
# 用法：bash scripts/verify-3828.sh <r1|r2|r3> [<row> ...]
#   r1 docs/evidence/3828/R1-notification-type-matrix.txt  类型标签表 + 6 夹具真实审核通知矩阵
#   r2 docs/evidence/3828/R2-regression-build.txt          既有 #3545/#3604 测试翻转回归 + 编译
#   r3 docs/evidence/3828/R3-docs.txt                      api/ui/cases 文档锚点静态检查
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源是 docs/evidence/3828/plan.md）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * go 用例日志经 scripts/go-test-guard.sh 判定确实执行用例（零用例判红）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-3]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3828.sh <r1|r2|r3> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3828.sh <r1|r2|r3> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3828
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# Go 测试环境（fresh worktree 无 backend/.env；临时目录在 home 盘避免 /tmp 配额）。
export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3828}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3828}"
export GIN_MODE=release
BUILD_ROOT="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
mkdir -p "$BUILD_ROOT/tmp"
export TMPDIR="$BUILD_ROOT/tmp"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"

# 证据产物自身（docs/evidence/<issue>/）与 tmp 不计入 dirty。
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

has_lit() { grep -Fq -- "$2" "$1" 2>/dev/null; }

R1_LABEL_TOKENS=(
  T3828_LABEL_STUDENT T3828_LABEL_TEACHER T3828_LABEL_WORK T3828_LABEL_OTHER
  T3828_LABEL_FALLBACK_EMPTY T3828_LABEL_FALLBACK_UNKNOWN T3828_LABEL_TRIM
)
R1_NOTIFY_TOKENS=(
  T3828_NOTIFY_STUDENT T3828_NOTIFY_TEACHER T3828_NOTIFY_WORK_REJECT T3828_NOTIFY_OTHER
  T3828_NOTIFY_FALLBACK_EMPTY T3828_NOTIFY_FALLBACK_UNKNOWN
  T3828_NO_GENERIC_FOR_KNOWN T3828_NO_INTERNAL_CODE T3828_NO_FACE_COPY
)

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3828 R1：secondDocTypeLabel 表驱动 + 6 夹具（student/teacher/work-reject/other/空/bogus）真实审核通知与驳回原因"
  local log="$WORK/go-r1.log" rc guard_rc=0 token
  ( cd "$REPO/backend" && heavy go test ./handlers -v -count=1 -timeout 15m \
      -run '^TestFaceReviewSecondDocType3828_' ) > "$log" 2>&1
  rc=$?
  if bash "$REPO/scripts/go-test-guard.sh" --log "$log" "verify-3828 r1" > "$WORK/guard.out" 2>&1; then
    cat "$WORK/guard.out"
  else
    cat "$WORK/guard.out"
    guard_rc=1
  fi
  grep -E '^(ok |--- (PASS|FAIL): )' "$log" | tail -30 || true

  if [ "$rc" -ne 0 ] || [ "$guard_rc" -ne 0 ]; then
    tail -40 "$log" | sed 's/^/# go: /'
    for token in "${R1_LABEL_TOKENS[@]}" "${R1_NOTIFY_TOKENS[@]}"; do emit "$token" "-"; done
    emit T3828_R1_TEST_EXIT "$rc"
  else
    for token in "${R1_LABEL_TOKENS[@]}" "${R1_NOTIFY_TOKENS[@]}"; do
      emit "$token" "$(token_of "$log" "$token" 0)"
    done
    emit T3828_R1_TEST_EXIT 0
  fi
  verify_lib_finish "$ISSUE"
}

R2_REQUIRED_TESTS=(
  TestFaceReviewNotify3545_Registration_Approve
  TestFaceReviewNotify3545_Registration_Reject
  TestFaceReviewNotify3545_SecondDoc_Approve
  TestFaceReviewNotify3545_SecondDoc_Reject
  TestFaceReviewSecondDoc3604_RejectSemantics
  TestFaceReviewSecondDoc3604_AllWireCodes
  TestFaceReviewSecondDoc3604_RegistrationRegression
)
R2_REG_TOKENS=(
  N3545_REG_APPROVE_TITLE N3545_REG_APPROVE_CONTENT
  N3545_REG_REJECT_TITLE N3545_REG_REJECT_CONTENT
  S3604_REG_BATCH_TEXT_UNCHANGED S3604_REG_NOTIFY_UNCHANGED
  S3604_IDENTITY_TEXT_UNCHANGED
)

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3828 R2：既有 #3545/#3604 测试翻转后通过 + registration/identity 文案逐字未变 + go build ./..."
  local log="$WORK/go-r2.log" rc=0 guard_rc=0 build_rc=0 flipped=0 reg_ok=1 name token
  ( cd "$REPO/backend" && heavy go test ./handlers -v -count=1 -timeout 15m \
      -run '^TestFaceReview(Notify3545_|SecondDoc3604_)' ) > "$log" 2>&1
  rc=$?
  if bash "$REPO/scripts/go-test-guard.sh" --log "$log" "verify-3828 r2" > "$WORK/guard2.out" 2>&1; then
    cat "$WORK/guard2.out"
  else
    cat "$WORK/guard2.out"
    guard_rc=1
  fi
  grep -E '^(ok |--- PASS: )' "$log" | tail -30 || true

  if [ "$rc" -eq 0 ] && [ "$guard_rc" -eq 0 ]; then
    flipped=1
    for name in "${R2_REQUIRED_TESTS[@]}"; do
      if ! grep -Fq -- "--- PASS: $name" "$log"; then
        flipped=0
      fi
    done
    for token in "${R2_REG_TOKENS[@]}"; do
      if [ "$(token_of "$log" "$token" 0)" != "1" ]; then
        reg_ok=0
      fi
    done
  else
    tail -40 "$log" | sed 's/^/# go: /'
    flipped=0
    reg_ok=0
  fi

  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
  build_rc=$?
  printf '# --- cd backend && go build ./... (exit=%s) ---\n' "$build_rc"
  tail -n 5 "$WORK/build.log" | sed 's/^/# build: /' || true

  if [ "$rc" -ne 0 ] || [ "$guard_rc" -ne 0 ]; then
    for token in "${R2_REG_TOKENS[@]}"; do emit "$token" "-"; done
    emit T3828_R2_TEST_EXIT "$rc"
  else
    for token in "${R2_REG_TOKENS[@]}"; do
      emit "$token" "$(token_of "$log" "$token" 0)"
    done
    emit T3828_R2_TEST_EXIT 0
  fi
  emit T3828_R2_GO_BUILD_EXIT "$build_rc"
  emit T3828_R2_FLIPPED_PASS "$flipped"
  emit T3828_R2_REG_UNCHANGED "$reg_ok"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3828 R3：api/ui/cases 文档同步按证件类型通知/驳回与历史空/未知回退口径"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" cases="docs/cases/id-photos.md"
  local v=0

  v=0
  if has_lit "$api" '#3828' \
     && has_lit "$api" '您的学生证认证已通过' \
     && has_lit "$api" '您的学生证已审核通过' \
     && has_lit "$api" '您的教职工证审核未通过，请重新提交' \
     && has_lit "$api" 'secondDocTypeLabel'; then
    v=1
  fi
  emit T3828_DOC_API_TYPED_NOTIFY "$v"

  v=0
  if has_lit "$api" '工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片' \
     && has_lit "$api" 'student→学生证' \
     && has_lit "$api" 'teacher→教职工证' \
     && has_lit "$api" 'other→其他证件'; then
    v=1
  fi
  emit T3828_DOC_API_TYPED_REJECT "$v"

  v=0
  if has_lit "$ui" '#3828' \
     && has_lit "$ui" '您的学生证认证已通过' \
     && has_lit "$ui" '您的教职工证审核未通过，请重新提交' \
     && has_lit "$ui" '工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片'; then
    v=1
  fi
  emit T3828_DOC_UI_TYPED_NOTIFY "$v"

  v=0
  if has_lit "$cases" '#3828' \
     && has_lit "$cases" '您的学生证认证已通过' \
     && has_lit "$cases" '您的教职工证审核未通过，请重新提交' \
     && has_lit "$cases" '学生证/教职工证/工作证/其他证件'; then
    v=1
  fi
  emit T3828_DOC_CASES_TYPED_NOTIFY "$v"

  v=0
  if has_lit "$api" '回退「第二证件」' \
     && has_lit "$ui" '回退「第二证件」' \
     && has_lit "$cases" '回退「第二证件」'; then
    v=1
  fi
  emit T3828_DOC_FALLBACK "$v"

  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-notification-type-matrix.txt" ;;
    r2) artifact="$OUT_DIR/R2-regression-build.txt" ;;
    r3) artifact="$OUT_DIR/R3-docs.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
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
