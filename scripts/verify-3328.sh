#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3328.sh — evidence runner for #3328
#   人脸重新提交只作废人脸批次（kind != 'second_doc'），第二证件复审批次独立存续；
#   唯一不变式由「每用户 1 个 pending」放宽为「每 (user_id, kind) 1 个 pending」。
#
# 用法：bash scripts/verify-3328.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]
#   r1   docs/evidence/3328/R1-second-doc-survives.txt
#        用户仅有 second_doc pending → POST /api/user/face-capture →
#        第二证件仍 pending（无 reject_reason）+ 新建人脸 pending，pending 总数 2。
#        → R1_SUBMIT_HTTP / R1_SECOND_DOC_SURVIVES / R1_SECOND_DOC_REJECT_REASON_EMPTY
#          / R1_REG_PENDING_CREATED / R1_PENDING_TOTAL
#   r2   docs/evidence/3328/R2-index-per-kind.txt
#        迁移 up/down 在真实 PG 上执行：新索引存在且为 (user_id, kind) 部分唯一索引、
#        旧索引消失、up 幂等、同 kind 第二条 pending 被拒、down 收敛并恢复旧索引。
#        → R2_INDEX_FOUND / R2_INDEX_UNIQUE / R2_INDEX_COLUMNS / R2_INDEX_PARTIAL
#          / R2_OLD_INDEX_ABSENT / R2_UP_IDEMPOTENT / R2_DUP_REG_REJECTED
#          / R2_DUP_SECOND_DOC_REJECTED / R2_DOWN_CONVERGED / R2_DOWN_INDEX_RESTORED
#   r3   docs/evidence/3328/R3-resubmit-kind-scope.txt
#        连续两次创建模式提交 → 只作废旧人脸批次，second_doc 不受影响。
#        → R3_OLD_REG_REJECTED / R3_OLD_REG_REASON / R3_SECOND_DOC_STILL_PENDING
#          / R3_PENDING_REG_COUNT / R3_PENDING_SECOND_DOC_COUNT
#   r4   docs/evidence/3328/R4-approve-no-duplicate.txt
#        人脸 approve 补建 second_doc 幂等（不重复造批）。
#        → R4_APPROVE_HTTP / R4_FACE_VERIFIED / R4_SECOND_DOC_TOTAL / R4_SECOND_DOC_PENDING
#   r5   docs/evidence/3328/R5-helper-requeue.txt
#        ensureSecondDocBatch 与 RequeueSecondDocBatches 与 kind 级不变式一致。
#        → R5_ENSURE_COEXISTS / R5_ENSURE_IDEMPOTENT / R5_REQUEUE_CREATED
#          / R5_REQUEUE_OPEN_SKIPPED
#   r6   docs/evidence/3328/R6-upload-other-regression.txt
#        人脸待审时上传第二证件不再撞旧唯一索引（存量 500 回归）。
#        → R6_UPLOAD_HTTP / R6_UPLOAD_CODE / R6_SECOND_DOC_PENDING / R6_ERROR_50004
#   r7   docs/evidence/3328/R7-docs.txt
#        三份文档口径同步（api.md / id-photos.md / account-lifecycle.md）。
#        → R7_API_DOC / R7_CASES_DOC / R7_ACCOUNT_DOC
#   r8   docs/evidence/3328/R8-build-compile.txt
#        go build ./... + go test ./handlers -run '^$'（编译冒烟）。
#        → R8_BUILD_EXIT / R8_COMPILE_SMOKE_EXIT
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`）、末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。兄弟行 artifact 未落盘时对账必然 FAIL（预期）：
#     生成证据时按 r1→r8 顺序跑完，再跑一遍即可全绿。
#   * 重命令（go build / go test）经 heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例 + `-run '^$'` 编译冒烟。
#
# 测试库由**环境**提供（POSTGRES_HOST / POSTGRES_PORT / POSTGRES_USER /
#   POSTGRES_PASSWORD / TUNELOOP_TEST_DB）；不可达时 go test 直接非 0（禁 skip）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      sed -n '3,50p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6|r7|r8) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3328.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3328.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3328
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="01ef1f5a79d8810811897a167cd95ae274609736"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3207/#3298 同口径的 15433 实例），绝不连开发库。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  # 本机 /tmp 是 tmpfs（usrquota 经常打满），Go 链接会 EDQUOT；构建临时目录落到 $HOME。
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

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**
# 改动（与 #3207/#3298 同口径）。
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
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout；值必须是整数）。
emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3328 … NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -E '^#3328 ' "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# check NAME WANT ACTUAL — 记录一行可读的比对结论（不产生 token）。
check() {
  local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then
    info "OK $name=$got"
    return 0
  fi
  info "MISMATCH $name want=$want got=$got"
  return 1
}

MODE_FAIL=0
ARTIFACT=""

run_go_test() { # <label> <run-regex> <logfile>
  local label="$1" selector="$2" log="$3"
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -8
  return $rc
}

case_common_headers() { # <title>
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "$1"
}

# row_go_case <row> <artifact> <title> <TestName> <NAME=WANT>...
row_go_case() {
  local row="$1" artifact="$2" title="$3" test_name="$4"
  shift 4
  ARTIFACT="$OUT_DIR/$artifact"
  BODY="$WORK/$row.body"
  : > "$BODY"
  test_db_env
  case_common_headers "$title"

  local rc
  run_go_test "${row^^}" "^${test_name}\$" "$WORK/$row.log"
  rc=$?
  info "go test ./handlers -run '^${test_name}\$' exit=$rc"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  local pair name want actual
  for pair in "$@"; do
    name="${pair%%=*}"
    want="${pair#*=}"
    actual="$(pick "$name" "$WORK/$row.log.clean")"
    check "$name" "$want" "$actual" || ok=0
    emit "$name" "$actual" || ok=0
  done
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r1() {
  row_go_case r1 R1-second-doc-survives.txt \
    "#3328 R1：人脸提交不再驳回 second_doc pending（POST /api/user/face-capture）" \
    TestFaceSubmitKeepsSecondDocPending3328 \
    R1_SUBMIT_HTTP=200 R1_SECOND_DOC_SURVIVES=1 R1_SECOND_DOC_REJECT_REASON_EMPTY=1 \
    R1_REG_PENDING_CREATED=1 R1_PENDING_TOTAL=2
}

row_r2() {
  row_go_case r2 R2-index-per-kind.txt \
    "#3328 R2：唯一索引改为 (user_id, kind) WHERE status='pending'（up/down 安全）" \
    TestFaceCapturePendingIndexPerKind3328 \
    R2_INDEX_FOUND=1 R2_INDEX_UNIQUE=1 R2_INDEX_COLUMNS=1 R2_INDEX_PARTIAL=1 \
    R2_OLD_INDEX_ABSENT=1 R2_UP_IDEMPOTENT=1 R2_DUP_REG_REJECTED=1 \
    R2_DUP_SECOND_DOC_REJECTED=1 R2_DOWN_CONVERGED=1 R2_DOWN_INDEX_RESTORED=1
}

row_r3() {
  row_go_case r3 R3-resubmit-kind-scope.txt \
    "#3328 R3：连续两次提交只作废上一条人脸批次" \
    TestFaceResubmitRejectsOnlyFaceBatch3328 \
    R3_OLD_REG_REJECTED=1 R3_OLD_REG_REASON=1 R3_SECOND_DOC_STILL_PENDING=1 \
    R3_PENDING_REG_COUNT=1 R3_PENDING_SECOND_DOC_COUNT=1
}

row_r4() {
  row_go_case r4 R4-approve-no-duplicate.txt \
    "#3328 R4：人脸 approve 后不重复造 second_doc 批次" \
    TestFaceApproveNoDuplicateSecondDoc3328 \
    R4_APPROVE_HTTP=200 R4_FACE_VERIFIED=1 R4_SECOND_DOC_TOTAL=1 R4_SECOND_DOC_PENDING=1
}

row_r5() {
  row_go_case r5 R5-helper-requeue.txt \
    "#3328 R5：ensureSecondDocBatch / RequeueSecondDocBatches 按 kind 判定" \
    TestSecondDocBatchCoexistsWithFacePending3328 \
    R5_ENSURE_COEXISTS=1 R5_ENSURE_IDEMPOTENT=1 R5_REQUEUE_CREATED=1 R5_REQUEUE_OPEN_SKIPPED=1

  # 本单翻转的既有断言（Case C 计数 3→4 / blockedPending 0→1；
  # _2435 的 pendingReg 0→1）必须在同一 artifact 留下 PASS/FAIL 行，
  # 不新增合同 token（#3328 Round 1 Bug 2）。
  local regress_rc
  run_go_test R5-REGRESS \
    '^(TestRequeueSecondDocBatches|TestRequeueSecondDocBatches_SkipsInactiveAndDeleted_2435)$' \
    "$WORK/r5-regress.log"
  regress_rc=$?
  info "go test ./handlers -run '^(TestRequeueSecondDocBatches|TestRequeueSecondDocBatches_SkipsInactiveAndDeleted_2435)\$' exit=$regress_rc"
  if [ "$regress_rc" != "0" ]; then
    info "MISMATCH R5-REGRESS want=0 got=$regress_rc"
    MODE_FAIL=1
  fi
}

row_r6() {
  row_go_case r6 R6-upload-other-regression.txt \
    "#3328 R6：人脸待审时上传第二证件不再 500（存量唯一键冲突回归）" \
    TestUploadSecondDocWhileFacePending3328 \
    R6_UPLOAD_HTTP=200 R6_UPLOAD_CODE=20000 R6_SECOND_DOC_PENDING=1 R6_ERROR_50004=0
}

row_r7() {
  ARTIFACT="$OUT_DIR/R7-docs.txt"
  BODY="$WORK/r7.body"
  : > "$BODY"
  case_common_headers "#3328 R7：三份文档口径同步（api.md / id-photos.md / account-lifecycle.md）"

  local api_line cases_line
  api_line="$(grep -F '作废同一用户的旧' docs/spec/api/api.md 2>/dev/null | head -n 1)"
  cases_line="$(grep -F '人脸重提只作废人脸批次（#3328）' docs/cases/id-photos.md 2>/dev/null | head -n 1)"

  local api_doc=0 cases_doc=0 account_doc=0
  if printf '%s' "$api_line" | grep -Fq 'second_doc' && printf '%s' "$api_line" | grep -Fq '#3328'; then
    api_doc=1
  fi
  if printf '%s' "$cases_line" | grep -Fq '每 (user_id, kind)' &&
    printf '%s' "$cases_line" | grep -Fq 'second_doc'; then
    cases_doc=1
  fi
  local new_hits old_hits account_line unique_claim=0 enumerated=0
  new_hits="$(grep -Fc 'uq_face_capture_batches_user_kind_pending' docs/ops/account-lifecycle.md 2>/dev/null || true)"
  old_hits="$(grep -Fc 'uq_face_capture_batches_user_pending' docs/ops/account-lifecycle.md 2>/dev/null || true)"
  account_line="$(grep -F 'uq_face_capture_batches_user_kind_pending' docs/ops/account-lifecycle.md 2>/dev/null | head -n 1)"
  # 否定断言（#3328 Round 1 Bug 1）：不得把「全部 kind 一并作废」写成注销独家语义。
  if grep -qE '注销是\**唯一' docs/ops/account-lifecycle.md 2>/dev/null; then
    unique_claim=1
  fi
  if printf '%s' "$account_line" | grep -Fq 'user_management_idcard.go' &&
    printf '%s' "$account_line" | grep -Fq 'user_staff.go'; then
    enumerated=1
  fi
  if [ "${new_hits:-0}" -ge 1 ] && [ "${old_hits:-0}" = "0" ] &&
    [ "$enumerated" = "1" ] && [ "$unique_claim" = "0" ]; then
    account_doc=1
  fi
  info "api.md create-mode line: ${api_line:-<missing>}"
  info "id-photos.md item 7: ${cases_line:-<missing>}"
  info "account-lifecycle.md new-index hits=${new_hits:-0} old-index hits=${old_hits:-0} unique-claim=${unique_claim} various-kind-entries=${enumerated}"

  local ok=1
  check R7_API_DOC 1 "$api_doc" || ok=0
  check R7_CASES_DOC 1 "$cases_doc" || ok=0
  check R7_ACCOUNT_DOC 1 "$account_doc" || ok=0
  emit R7_API_DOC "$api_doc" || ok=0
  emit R7_CASES_DOC "$cases_doc" || ok=0
  emit R7_ACCOUNT_DOC "$account_doc" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r8() {
  ARTIFACT="$OUT_DIR/R8-build-compile.txt"
  BODY="$WORK/r8.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3328 R8：go build ./... + go test ./handlers -run '^$'（编译冒烟）"

  local build_rc smoke_rc
  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$WORK/r8-build.log" 2>&1
  build_rc=$?
  info "go build ./... exit=$build_rc"
  tail -5 "$WORK/r8-build.log" | sed 's/^/# build: /' | tee -a "$BODY" >/dev/null

  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run '^$' -count=1
  ) > "$WORK/r8-smoke.log" 2>&1
  smoke_rc=$?
  strip_ansi "$WORK/r8-smoke.log" > "$WORK/r8-smoke.log.clean"
  info "go test ./handlers -run '^$' (compile smoke) exit=$smoke_rc"
  grep -E '^(ok|FAIL|PASS|FATAL)' "$WORK/r8-smoke.log.clean" | sed 's/^/# smoke: /' | tee -a "$BODY" >/dev/null

  local ok=1
  check R8_BUILD_EXIT 0 "$build_rc" || ok=0
  check R8_COMPILE_SMOKE_EXIT 0 "$smoke_rc" || ok=0
  emit R8_BUILD_EXIT "$build_rc" || ok=0
  emit R8_COMPILE_SMOKE_EXIT "$smoke_rc" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

# --- 逐行执行 -----------------------------------------------------------------
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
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
  # 生成阶段（兄弟 artifact 尚未落盘）允许继续跑后续行；最终对账在最后一行完成。
  if [ "$FINISH_RC" != "0" ] && [ "${#ROWS[@]}" = "1" ]; then
    exit "$FINISH_RC"
  fi
done

exit 0
