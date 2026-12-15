#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3166.sh — evidence runner for #3166
#   （证件变更复审回流：kind=identity 批次 + PC 审核队列 kind 词表 + 文档同步）
#
# 用法：bash scripts/verify-3166.sh <r1|...|r7> [<row> ...]
#   r1  docs/evidence/3166/R1-requeue-upload.txt
#   r2  docs/evidence/3166/R2-requeue-delete-admin.txt
#   r3  docs/evidence/3166/R3-requeue-putme.txt
#   r4  docs/evidence/3166/R4-requeue-closure.txt
#   r5  docs/evidence/3166/R5-pc-kind-label.txt
#   r6  docs/evidence/3166/R6-docs.txt
#   r7  docs/evidence/3166/R7-regression.txt
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL；token 唯一来源是计划
# `## Evidence Contract`（source scripts/verify-lib.sh + verify_lib_finish 对账）。
# 重命令（go test / go build）经 heavy-run.sh 走 host 锁；只跑 -run 定向用例。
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
    r[1-7]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3166.sh <r1..r7> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3166.sh <r1..r7> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3166
PC="frontend-pc"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR:MISSING_INFRA heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }
HEAVY_TIMEOUT="${OPENCODE_LOCK_TIMEOUT:-1800}"

heavy() {
  "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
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
  local name="$1" file="$2" prefix="${3:-#3166}" value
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

carry() { # <log> <name>...
  local log="$1" name value
  shift
  for name in "$@"; do
    value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9-]+" "$log" 2>/dev/null \
      | grep -oE "${name}=[0-9-]+" | head -n 1 | cut -d= -f2-)"
    if [ -z "$value" ]; then
      echo "MISSING_TOKEN:$name" >&2
      emit "$name" -1 || true
      MODE_FAIL=1
      continue
    fi
    emit "$name" "$value" || MODE_FAIL=1
  done
}

emit_pick() { # <log> <name>...
  local log="$1" name
  shift
  for name in "$@"; do
    emit "$name" "$(pick "$name" "$log")"
  done
}

case_common_headers() {
  info "FIX_REF=$(git rev-parse "${FIX_REF:-HEAD}")"
  info "$1"
}

# ---------------------------------------------------------------------------
# R1
# ---------------------------------------------------------------------------
row_r1() {
  ARTIFACT="$OUT_DIR/R1-requeue-upload.txt"
  BODY="$WORK/r1.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3166 R1：已采录用户重传正/背面 → 恰 1 个 kind=identity pending（幂等）"

  local log="$WORK/r1.log" rc
  run_go_test "R1" '^TestIdentityRequeueOnUpload3166$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentityRequeueOnUpload3166\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    REQ_CREATE_IDENTITY_BATCH REQ_IDEMPOTENT_REPEAT REQ_SINGLE_PENDING \
    REQ_FIRST_TIME_NO_BATCH REQ_INCOMPLETE_PHOTOS_NO_BATCH
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R2
# ---------------------------------------------------------------------------
row_r2() {
  ARTIFACT="$OUT_DIR/R2-requeue-delete-admin.txt"
  BODY="$WORK/r2.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3166 R2：删除不成批 + 管理员上传/删除同口径 + 不抢占已有 pending"

  local log="$WORK/r2.log" rc
  run_go_test "R2" '^TestIdentityRequeueDeleteAndAdmin3166$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentityRequeueDeleteAndAdmin3166\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    REQ_DELETE_NO_BATCH REQ_ADMIN_UPLOAD_BATCH REQ_ADMIN_DELETE_NO_BATCH \
    REQ_PENDING_SECOND_DOC_SKIP REQ_SECOND_DOC_STILL_PENDING
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R3
# ---------------------------------------------------------------------------
row_r3() {
  ARTIFACT="$OUT_DIR/R3-requeue-putme.txt"
  BODY="$WORK/r3.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3166 R3：PUT /api/users/me 改照片回流；同值重复提交不入队"

  local log="$WORK/r3.log" rc
  run_go_test "R3" '^TestIdentityRequeuePutMe3166$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentityRequeuePutMe3166\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" PUTME_REQUEUE_BATCH PUTME_SAME_VALUE_NO_BATCH
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R4
# ---------------------------------------------------------------------------
row_r4() {
  ARTIFACT="$OUT_DIR/R4-requeue-closure.txt"
  BODY="$WORK/r4.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3166 R4：重传 → 40310 审核中文案 → approve identity → 下单放行"

  local log="$WORK/r4.log" rc
  run_go_test "R4" '^TestIdentityRequeueClosure3166$' "$log"
  rc=$?
  info "go test ./handlers -run '^TestIdentityRequeueClosure3166\$' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit_pick "$log.clean" \
    ORDER_REUPLOAD_CODE ORDER_REUPLOAD_REASONS_NOT_VERIFIED ORDER_REUPLOAD_MSG_REVIEW \
    APPROVE_IDENTITY_RESTORES_VERIFIED APPROVE_IDENTITY_METHOD_MANUAL \
    ORDER_AFTER_APPROVE_CODE
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R5
# ---------------------------------------------------------------------------
count_page_wired() {
  grep -o 'faceReviewKindLabel(' "$PC/src/pages/admin/face-review/index.jsx" 2>/dev/null | wc -l | tr -d ' '
}

count_page_hardcode() {
  grep -cE "second_doc' \? '第二证件复审' : '注册核身'|第二证件复审</Tag> : <Tag>注册核身" \
    "$PC/src/pages/admin/face-review/index.jsx" 2>/dev/null | tr -d ' '
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-pc-kind-label.txt"
  BODY="$WORK/r5.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3166 R5：PC 审核队列 kind 词表（node 真值表 + 页面接线只读断言）"

  local log="$WORK/r5.log" rc
  (
    cd "$REPO/$PC" || exit 2
    node --test tests/faceReviewKind.test.mjs
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E 'Test Files|Tests  |# (pass|fail)|faceReviewKind' "$log.clean" | tee -a "$BODY" | head -20 || true
  info "node --test tests/faceReviewKind.test.mjs exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  carry "$log.clean" KIND_IDENTITY_LABEL KIND_SECOND_DOC_LABEL KIND_DEFAULT_LABEL

  local wired hardcode
  wired="$(count_page_wired)"
  hardcode="$(count_page_hardcode)"
  check KIND_PAGE_WIRED 2 "$wired" || true
  emit KIND_PAGE_WIRED "$wired"
  check KIND_PAGE_HARDCODE_LEFT 0 "$hardcode" || true
  emit KIND_PAGE_HARDCODE_LEFT "$hardcode"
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
  ARTIFACT="$OUT_DIR/R6-docs.txt"
  BODY="$WORK/r6.body"; : > "$BODY"
  MODE_FAIL=0
  case_common_headers "#3166 R6：文档口径同步（复审生命周期 + kind=identity 批次副作用）"

  local v=0
  if has_all docs/cases/id-photos.md '证件变更复审回流（#3166）' 'kind=identity' '回流条件' '审核通过.*face_verified=true'; then v=1; fi
  check DOC_CASES_REQUEUE_LIFECYCLE 1 "$v" || true
  emit DOC_CASES_REQUEUE_LIFECYCLE "$v"

  v=0
  if has_all docs/cases/id-photos.md '删除不成批' '首传不入队' '双面不齐'; then v=1; fi
  check DOC_CASES_DELETE_NO_BATCH 1 "$v" || true
  emit DOC_CASES_DELETE_NO_BATCH "$v"

  v=0
  if has_all docs/spec/api/api.md 'kind=identity' '幂等投递' '删除任一面后双面不齐故不成批'; then v=1; fi
  check DOC_API_IDENTITY_BATCH 1 "$v" || true
  emit DOC_API_IDENTITY_BATCH "$v"

  local expansion=0
  if grep -qE 'no_second_doc|40310.{0,120}second_doc_not_verified' docs/cases/id-photos.md docs/spec/api/api.md 2>/dev/null; then
    expansion=1
  fi
  local reasons_line=0
  if grep -Fq 'data.reasons: ["no_id_photo" | "not_verified"]' docs/spec/api/api.md 2>/dev/null; then reasons_line=1; fi
  v=0
  if [ "$expansion" = "0" ] && [ "$reasons_line" = "1" ]; then v=1; fi
  check DOC_NO_40310_EXPANSION 1 "$v" || true
  emit DOC_NO_40310_EXPANSION "$v"
  return $MODE_FAIL
}

# ---------------------------------------------------------------------------
# R7
# ---------------------------------------------------------------------------
row_r7() {
  ARTIFACT="$OUT_DIR/R7-regression.txt"
  BODY="$WORK/r7.body"; : > "$BODY"
  MODE_FAIL=0
  test_db_env
  case_common_headers "#3166 R7：受影响既有用例族 + 编译冒烟 + go build + PC node 用例"

  local log="$WORK/r7.log" rc
  local selector='^(TestIdPhotoUploadPersistsAndDeletes|TestIdPhotoAdminUploadDelete|TestUploadIDPhoto_SecondDocTriggersReview|TestDeleteIdPhotoOther2305_ClearsAndRejectsBatch|TestEnsureSecondDocBatch2305_Idempotent|TestFaceReview_.*|TestIdentityRequeue.*3166)$'
  run_go_test "R7" "$selector" "$log"
  rc=$?
  info "go test ./handlers -run '$selector' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1
  emit REG_SUITE_EXIT "$rc"

  local blog="$WORK/r7.build.log" brc
  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$blog" 2>&1
  brc=$?
  info "cd backend && go build ./... exit=$brc"
  [ "$brc" = "0" ] || { tail -20 "$blog" | tee -a "$BODY"; MODE_FAIL=1; }
  emit BUILD_EXIT "$brc"

  local clog="$WORK/r7.compile.log" crc
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./... -run '^$' -count=1
  ) > "$clog" 2>&1
  crc=$?
  info "cd backend && go test ./... -run '^\$' -count=1 exit=$crc"
  [ "$crc" = "0" ] || { tail -20 "$clog" | tee -a "$BODY"; MODE_FAIL=1; }
  emit COMPILE_SMOKE_EXIT "$crc"

  local nlog="$WORK/r7.node.log" nrc
  (
    cd "$REPO/$PC" || exit 2
    node --test tests/faceReviewKind.test.mjs
  ) > "$nlog" 2>&1
  nrc=$?
  strip_ansi "$nlog" > "$nlog.clean"
  grep -E 'Test Files|Tests  |# (pass|fail)' "$nlog.clean" | tee -a "$BODY" | head -10 || true
  info "node --test tests/faceReviewKind.test.mjs exit=$nrc"
  [ "$nrc" = "0" ] || MODE_FAIL=1
  emit PC_NODE_TEST_EXIT "$nrc"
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
    r1) echo R1-requeue-upload.txt ;;
    r2) echo R2-requeue-delete-admin.txt ;;
    r3) echo R3-requeue-putme.txt ;;
    r4) echo R4-requeue-closure.txt ;;
    r5) echo R5-pc-kind-label.txt ;;
    r6) echo R6-docs.txt ;;
    r7) echo R7-regression.txt ;;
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
