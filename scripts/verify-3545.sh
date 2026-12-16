#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3545.sh — evidence runner for #3545
#   第二证件复审（second_doc）审核结果通知使用第二证件语义，registration 文案不变
#
# 用法：bash scripts/verify-3545.sh <r1|r2|r3|r4> [<row> ...]
#   r1 docs/evidence/3545/R1-second-doc-notify.txt        second_doc reject/approve 通知 + 状态不变式
#   r2 docs/evidence/3545/R2-registration-notify-unchanged.txt  registration 通知文案逐字保留
#   r3 docs/evidence/3545/R3-build-regression.txt         go build ./... + 既有 face-review 定向回归
#   r4 docs/evidence/3545/R4-docs.txt                     核心文档（api.md / ui.md）口径同步
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL（verify_lib_finish 对账；
#     token 的唯一源是 docs/evidence/3545/plan.md 的 ## Evidence Contract）。
#   * FIX_REF 可在 fix 提交后 pin 为不可变 commit（默认 HEAD）。
#   * 重命令（go test / go build）经 heavy-run.sh（host 锁只覆盖单条命令）。
#   * go 用例日志经 scripts/go-test-guard.sh 判定确实执行用例（零用例判红）。
#   * 不跑全量 go test ./...（全量回归由批次 gate 承担）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-4]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3545.sh <r1..r4> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3545.sh <r1..r4> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3545
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# Test DB env (same defaults as other repo evidence runners; fresh worktrees
# have no untracked backend/.env, so the handlers test DB must be explicit).
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true (#2454/#3125).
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

log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

guard_log() { # <log> <label> -> 0/1（零用例判红）
  if bash "$REPO/scripts/go-test-guard.sh" --log "$1" "$2" > "$WORK/guard.out" 2>&1; then
    cat "$WORK/guard.out"
    return 0
  fi
  cat "$WORK/guard.out"
  return 1
}

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3545 R1：second_doc 批次审核通知按第二证件语义（reject/approve），不出现人脸核身/实名认证文案，且不改变人脸状态与同用户 registration pending"
  local log="$WORK/go-r1.log" rc
  ( cd "$REPO/backend" && heavy go test ./handlers -v -run '^TestFaceReviewNotify3545_SecondDoc' -count=1 ) > "$log" 2>&1
  rc=$?
  local guard_rc=0
  guard_log "$log" "verify-3545 r1" || guard_rc=1
  grep -E '^(ok |FAIL|--- (PASS|FAIL): TestFaceReviewNotify3545)' "$log" | tail -20 || true
  if [ "$rc" -ne 0 ] || [ "$guard_rc" -ne 0 ]; then
    [ "$rc" -ne 0 ] || rc=1
    tail -30 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in N3545_SD_REJECT_TITLE N3545_SD_REJECT_CONTENT N3545_SD_REJECT_NO_FACE_COPY \
           N3545_SD_REJECT_NTYPE N3545_SD_REJECT_REG_PENDING_KEPT \
           N3545_SD_APPROVE_TITLE N3545_SD_APPROVE_CONTENT N3545_SD_APPROVE_NO_FACE_COPY \
           N3545_SD_APPROVE_NTYPE N3545_SD_APPROVE_FACE_UNCHANGED; do
    emit "$t" "$(log_token "$t" "$log" 0)"
  done
  emit N3545_SD_TEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3545 R2：registration 批次 approve/reject 通知保持原人脸核身文案与 ntype=id_verify 不变"
  local log="$WORK/go-r2.log" rc
  ( cd "$REPO/backend" && heavy go test ./handlers -v -run '^TestFaceReviewNotify3545_Registration' -count=1 ) > "$log" 2>&1
  rc=$?
  local guard_rc=0
  guard_log "$log" "verify-3545 r2" || guard_rc=1
  grep -E '^(ok |FAIL|--- (PASS|FAIL): TestFaceReviewNotify3545)' "$log" | tail -20 || true
  if [ "$rc" -ne 0 ] || [ "$guard_rc" -ne 0 ]; then
    [ "$rc" -ne 0 ] || rc=1
    tail -30 "$log" | sed 's/^/# go: /'
  fi
  local t
  for t in N3545_REG_APPROVE_TITLE N3545_REG_APPROVE_CONTENT \
           N3545_REG_REJECT_TITLE N3545_REG_REJECT_CONTENT N3545_REG_NTYPE; do
    emit "$t" "$(log_token "$t" "$log" 0)"
  done
  emit N3545_REG_TEST_EXIT "$rc"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3545 R3：go build ./... 通过且既有 face-review 定向测试（approve/reject/second_doc）不回归"
  local build_log="$WORK/go-build.log" test_log="$WORK/go-test-r3.log"
  local build_rc=0 test_rc=0 guard_rc=0
  ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1
  build_rc=$?
  if [ "$build_rc" -ne 0 ]; then
    tail -30 "$build_log" | sed 's/^/# go-build: /'
  fi
  ( cd "$REPO/backend" && heavy go test ./handlers -v -run '^TestFaceReview_(Approve|Reject|SecondDoc)' -count=1 ) > "$test_log" 2>&1
  test_rc=$?
  guard_log "$test_log" "verify-3545 r3" || guard_rc=1
  grep -E '^(ok |FAIL|--- (PASS|FAIL): TestFaceReview_)' "$test_log" | tail -30 || true
  if [ "$test_rc" -ne 0 ] || [ "$guard_rc" -ne 0 ]; then
    [ "$test_rc" -ne 0 ] || test_rc=1
    tail -30 "$test_log" | sed 's/^/# go: /'
  fi
  local approve_pass=0 reject_pass=0
  if grep -qE '^--- PASS: TestFaceReview_Approve([ (]|$)' "$test_log"; then approve_pass=1; fi
  if grep -qE '^--- PASS: TestFaceReview_Reject([ (]|$)' "$test_log"; then reject_pass=1; fi
  emit N3545_GO_BUILD_EXIT "$build_rc"
  emit N3545_FACE_REVIEW_TESTS_EXIT "$test_rc"
  emit N3545_EXISTING_APPROVE_PASS "$approve_pass"
  emit N3545_EXISTING_REJECT_PASS "$reject_pass"
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3545 R4：核心文档同步第二证件通知文案与 ntype=id_verify 兼容口径，并保留人脸批次通知条目"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md"
  has_all() {
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -Fq -- "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
    done
    printf '1'
  }
  local doc_api doc_ui doc_face doc_ntype
  doc_api="$(has_all "$api" '#3545' '审核结果通知' 'kind=second_doc' '第二证件审核已通过' '您的第二证件已审核通过' '第二证件审核未通过，请重新提交' '您的第二证件审核未通过，请重新提交。原因：' 'ntype=id_verify')"
  doc_ui="$(has_all "$ui" '#3545' '第二证件复审批次审核通过/驳回' 'kind=second_doc' '第二证件审核已通过' '第二证件审核未通过，请重新提交' 'ntype=id_verify' '不改变 `id_verify_status` 五态')"
  doc_face="$(has_all "$ui" '人脸批次审核通过/驳回' '复用 face-review 通知')"
  doc_ntype="$(has_all "$api" '不新增通知类型' 'ntype=id_verify' '无需数据迁移')"
  emit N3545_DOC_API_SECOND_DOC "$doc_api"
  emit N3545_DOC_UI_SECOND_DOC "$doc_ui"
  emit N3545_DOC_UI_FACE_KEPT "$doc_face"
  emit N3545_DOC_NTYPE_COMPAT "$doc_ntype"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-second-doc-notify.txt" ;;
    r2) artifact="$OUT_DIR/R2-registration-notify-unchanged.txt" ;;
    r3) artifact="$OUT_DIR/R3-build-regression.txt" ;;
    r4) artifact="$OUT_DIR/R4-docs.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done

exit "$rc_all"
