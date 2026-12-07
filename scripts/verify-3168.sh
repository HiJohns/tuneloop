#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3168.sh — evidence runner for #3168
#   顾客自助注销端点（软删 + IAM 终态 + 微信解绑 + 核身批次作废 + 重新注册前置收口）
#
# 用法：bash scripts/verify-3168.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9|r10>
#   r1  docs/evidence/3168/R1-account-cancel-success.txt
#       正向注销：200/20000；本地软删 + status=deleted；pending 核身批次 → rejected
#       + reject_reason；approved 批次不动；SELF_CANCEL 审计；IAM 顺序
#       UpdateUser(解绑) → DeleteUser；iam_cleanup=done。
#   r2  docs/evidence/3168/R2-active-orders-block.txt
#       2 条进行中订单（in_lease / deposit_refunding）+ 1 条终态订单 → 409/40921
#       count=2，本地/审计/批次零变更，IAM 写 0 次。
#   r3  docs/evidence/3168/R3-unsettled-bills-block.txt
#       1 条 payment_shortfall pending + 1 条 settlements 待退 → 409/40922
#       count=2（两类各 1），零变更，IAM 写 0 次。
#   r4  docs/evidence/3168/R4-confirm-and-password.txt
#       (a) 缺 confirm_text (b) 错文本 (c) 无绑定缺密码 → 400/40002；
#       (d) 密码错 → 409/40923；四例零写入。
#   r5  docs/evidence/3168/R5-wxbound-no-password.txt
#       微信绑定账户免密码注销：200/20000 + wx_unbound + 审计 has_credential=false
#       + IAM 解绑调用。
#   r6  docs/evidence/3168/R6-post-cancel-lockout.txt
#       中间件 enforceSubjectValidity：status=deleted 与既有 inactive 均 401/40106。
#   r7  docs/evidence/3168/R7-reregister-precondition.txt
#       已注销账户不被 create-or-get 复用、活跃账户仍复用、findLocalUserForSync
#       不命中软删行、命中存活行。
#   r8  docs/evidence/3168/R8-iam-terminal-failure.txt
#       IAM 终态写失败 → 502/50000，本地零写入，DeleteUser 0 次。
#   r9  docs/evidence/3168/R9-iam-cleanup-failure.txt
#       IAM 清理失败 → 200/20000 + iam_cleanup=pending + 两条审计，本地已软删。
#   r10 docs/evidence/3168/R10-docs-and-route.txt
#       路由进入注册表 + 三份文档静态核验。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact（其余行未落盘时对账必然 FAIL，属预期）。
#   * 重命令（go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），脚本不写死主机名；数据库不可达时
#   `go test` 直接非 0（禁 skip），不静默判绿。
#
# 产物生成顺序：`verify_lib_finish` 对账**全部**合同行，兄弟产物未落盘时本行末行
#   必然 `RESULT: FAIL`（预期）。推荐顺序 r1 → … → r10，然后再跑一遍（幂等）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3168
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

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log -1 --format=%H --grep="^fix(issue-$ISSUE)" 2>/dev/null || true)"
fi
export FIX_REF="${FIX_REF:-HEAD}"

# 一次性测试库（与 #3061/#3091/#3126/#3136 同口径的 15433 实例），绝不连开发库。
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
  # 本机 /tmp 是 tmpfs（<1GB），Go 链接会 ENOSPC；构建临时目录落到 $HOME。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY="$WORK/body.txt"
: > "$BODY"

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**改动。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

provenance_line() {
  local sha short
  sha="$(git rev-parse "${FIX_REF}^{commit}" 2>/dev/null)" || return 2
  if [ "$FIX_REF" != "HEAD" ] && ! git merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
    echo "ERROR: FIX_REF=$FIX_REF is not an ancestor of HEAD (stale artifact reference)" >&2
    return 2
  fi
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(repo_dirty)"
}

# provenance 由 verify-lib 生成（FIX_REF 归属），首行逐字写入 artifact。
PROVENANCE="$WORK/provenance.txt"
if ! verify_lib_provenance "$ISSUE" > "$PROVENANCE"; then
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3168 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3168 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

MODE_FAIL=0

run_go_test() { # <label> <package> <run-regex> <logfile>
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

# tokens_from <prefix> <logfile> <NAME> [<NAME> ...]
tokens_from() {
  local prefix="$1" log="$2"
  shift 2
  local name value
  for name in "$@"; do
    value="$(pick "$name" "$log")"
    emit "${prefix}_${name}" "$value"
  done
}

# finish_artifact <artifact-path>
# 末行由 verify_lib_finish 的合同对账结果决定；本模式自检失败一律 FAIL。
finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  {
    cat "$PROVENANCE"
    cat "$BODY"
    printf '%s\n' "$result_line"
  } > "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 20
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") exit 0 ;;
    *) exit 1 ;;
  esac
}

case "$MODE" in
  r1)
    ARTIFACT="$OUT_DIR/R1-account-cancel-success.txt"
    test_db_env
    run_go_test "R1" ./handlers '^TestAccountCancelSuccess3168$' "$WORK/r1.log" || MODE_FAIL=1
    tokens_from R1 "$WORK/r1.log" HTTP CODE LOCAL_DELETED LOCAL_STATUS_DELETED \
      FACE_PENDING_REJECTED FACE_REJECT_REASON FACE_APPROVED_UNTOUCHED \
      AUDIT_SELF_CANCEL IAM_UPDATE_FIRST IAM_DELETE_SECOND IAM_UNBIND IAM_CLEANUP_DONE OK
    finish_artifact "$ARTIFACT"
    ;;
  r2)
    ARTIFACT="$OUT_DIR/R2-active-orders-block.txt"
    test_db_env
    run_go_test "R2" ./handlers '^TestAccountCancelActiveOrdersBlock3168$' "$WORK/r2.log" || MODE_FAIL=1
    tokens_from R2 "$WORK/r2.log" HTTP CODE COUNT LOCAL_UNCHANGED AUDIT_ROWS IAM_WRITES OK
    finish_artifact "$ARTIFACT"
    ;;
  r3)
    ARTIFACT="$OUT_DIR/R3-unsettled-bills-block.txt"
    test_db_env
    run_go_test "R3" ./handlers '^TestAccountCancelUnsettledBillsBlock3168$' "$WORK/r3.log" || MODE_FAIL=1
    tokens_from R3 "$WORK/r3.log" HTTP CODE COUNT SHORTFALL_ITEM REFUND_ITEM LOCAL_UNCHANGED IAM_WRITES OK
    finish_artifact "$ARTIFACT"
    ;;
  r4)
    ARTIFACT="$OUT_DIR/R4-confirm-and-password.txt"
    test_db_env
    run_go_test "R4" ./handlers '^TestAccountCancelConfirmAndPassword3168$' "$WORK/r4.log" || MODE_FAIL=1
    tokens_from R4 "$WORK/r4.log" CONFIRM_MISSING_HTTP CONFIRM_MISSING_CODE \
      CONFIRM_MISMATCH_HTTP CONFIRM_MISMATCH_CODE PASSWORD_REQUIRED_HTTP PASSWORD_REQUIRED_CODE \
      WRONG_PASSWORD_HTTP WRONG_PASSWORD_CODE LOCAL_UNCHANGED IAM_WRITES OK
    finish_artifact "$ARTIFACT"
    ;;
  r5)
    ARTIFACT="$OUT_DIR/R5-wxbound-no-password.txt"
    test_db_env
    run_go_test "R5" ./handlers '^TestAccountCancelWxBoundNoPassword3168$' "$WORK/r5.log" || MODE_FAIL=1
    tokens_from R5 "$WORK/r5.log" HTTP CODE WX_UNBOUND AUDIT_HAS_CREDENTIAL IAM_UNBIND OK
    finish_artifact "$ARTIFACT"
    ;;
  r6)
    ARTIFACT="$OUT_DIR/R6-post-cancel-lockout.txt"
    test_db_env
    run_go_test "R6" ./middleware '^TestEnforceSubjectValidity_UserDeletedStatus_Returns40106$' "$WORK/r6.log" || MODE_FAIL=1
    tokens_from R6 "$WORK/r6.log" INACTIVE_40106 DELETED_40106 OK
    finish_artifact "$ARTIFACT"
    ;;
  r7)
    ARTIFACT="$OUT_DIR/R7-reregister-precondition.txt"
    test_db_env
    run_go_test "R7" ./handlers '^TestAccountCancelReregisterPrecondition3168$' "$WORK/r7.log" || MODE_FAIL=1
    tokens_from R7 "$WORK/r7.log" REUSED_DELETED REUSED_ACTIVE SYNC_MATCHES_DELETED SYNC_MATCHES_ACTIVE OK
    finish_artifact "$ARTIFACT"
    ;;
  r8)
    ARTIFACT="$OUT_DIR/R8-iam-terminal-failure.txt"
    test_db_env
    run_go_test "R8" ./handlers '^TestAccountCancelIAMTerminalFailure3168$' "$WORK/r8.log" || MODE_FAIL=1
    tokens_from R8 "$WORK/r8.log" HTTP CODE LOCAL_UNCHANGED LOCAL_WRITES IAM_DELETE_CALLS OK
    finish_artifact "$ARTIFACT"
    ;;
  r9)
    ARTIFACT="$OUT_DIR/R9-iam-cleanup-failure.txt"
    test_db_env
    run_go_test "R9" ./handlers '^TestAccountCancelIAMCleanupFailure3168$' "$WORK/r9.log" || MODE_FAIL=1
    tokens_from R9 "$WORK/r9.log" HTTP CODE CLEANUP_PENDING AUDIT_SELF_CANCEL AUDIT_CLEANUP_FAILED LOCAL_DELETED OK
    finish_artifact "$ARTIFACT"
    ;;
  r10)
    ARTIFACT="$OUT_DIR/R10-docs-and-route.txt"
    # 端点注册表快照先落文件：`set -o pipefail` 下 producer 被 grep 早退 SIGPIPE
    # 会让管道状态非 0，逐行判定会假阴性。
    if ! bash scripts/api-endpoint-check.sh --extract > "$WORK/endpoints.txt" 2>/dev/null; then
      info "WARN: endpoint registry extraction failed"
      : > "$WORK/endpoints.txt"
    fi
    info "registry=$(grep -c . "$WORK/endpoints.txt") endpoints"
    route_hit=0
    if grep -qx 'POST /api/user/account/cancel' "$WORK/endpoints.txt"; then
      route_hit=1
    fi
    emit R10_ROUTE_IN_REGISTRY "$route_hit"

    doc_endpoint=0
    if grep -qF 'POST /api/user/account/cancel' docs/spec/api/api.md; then doc_endpoint=1; fi
    emit R10_API_DOC_ENDPOINT "$doc_endpoint"

    doc_codes=0
    if grep -qF '40921' docs/spec/api/api.md && grep -qF '40922' docs/spec/api/api.md \
      && grep -qF '40923' docs/spec/api/api.md; then doc_codes=1; fi
    emit R10_API_DOC_CODES "$doc_codes"

    lifecycle_section=0
    if grep -qF '## 自助注销' docs/ops/account-lifecycle.md; then lifecycle_section=1; fi
    emit R10_LIFECYCLE_SECTION "$lifecycle_section"

    features_row=0
    if grep -qF '账号注销' docs/spec/features.md; then features_row=1; fi
    emit R10_FEATURES_ROW "$features_row"

    ok=$([ "$route_hit" = 1 ] && [ "$doc_endpoint" = 1 ] && [ "$doc_codes" = 1 ] \
      && [ "$lifecycle_section" = 1 ] && [ "$features_row" = 1 ] && echo 1 || echo 0)
    emit R10_OK "$ok"
    [ "$ok" = "1" ] || MODE_FAIL=1
    finish_artifact "$ARTIFACT"
    ;;
esac
