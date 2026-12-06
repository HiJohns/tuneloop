#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3136.sh — evidence runner for #3136
#   创建商户后添加新管理员必 409（新用户 tenant_id 锚商户 org 被跨租户校验误判）；
#   重试 201 但未加成员
#
# 用法：bash scripts/verify-3136.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3136/R1-add-admin-redgreen.txt
#       同一用例（TestMerchantAddMemberAnchor3136）在**修前 handler**（`-overlay`
#       换回 <FIX_REF>^ 的 merchant_member.go）与**修后 handler** 各跑一次：
#       修前 409/40911 + 0 行，修后 201/20100 + 1 行（锚 = 商户 org）+ admin_uid 未变
#       + IAM bind 目标 = 商户 org。
#       → RED_ADD_STATUS / RED_ADD_CODE / RED_MEMBERS
#         / GREEN_ADD_STATUS / GREEN_ADD_CODE / GREEN_MEMBERS
#         / GREEN_MEMBER_ANCHOR_OK / GREEN_USER_ANCHOR_OK
#         / GREEN_ADMIN_UID_UNCHANGED / GREEN_IAM_BIND_ORG_OK / R1_OK
#   r2  docs/evidence/3136/R2-retry-idempotent.txt
#       同一 body 连发两次，目标账号在 IAM 列表**第 2 页**（100 条填充 + 目标）：
#       两次都 201、第二次 already_member、成员仍 1 行、只创建 1 次账号、列表读 2 页。
#       → FIRST_STATUS / FIRST_MEMBERS / RETRY_STATUS / RETRY_CODE / RETRY_ALREADY_MEMBER
#         / RETRY_MEMBERS / RETRY_DUP_ROWS / RETRY_IAM_CREATE_CALLS / RETRY_LIST_PAGES / R2_OK
#   r3  docs/evidence/3136/R3-scope-conflict-resume.txt
#       三种归属夹具（同 tenant 另一商户锚 / 登录名属于其他账号 / 本地同锚行待续做）
#       + 同租户其它 org 账号负例（不得静默续做）
#       + 损坏列表信封（显式 WARN 后继续创建）与 POST 409 重扫（类型化冲突）。
#       → OTHER_MERCHANT_* / ACCOUNT_CONFLICT_* / RESUME_* / TENANT_PEER_*
#         / CORRUPT_ENVELOPE_* / RESCAN_* / R3_OK
#   r4  docs/evidence/3136/R4-failure-semantics.txt
#       全失败 → 502/50000 + 中文 + 无 bind_errors；部分成功 → 201 + directly_added 1
#       + bind_errors 1；`go build ./...` + 编译冒烟 + 邻居 4 例。
#       → ALLFAIL_* / PARTIAL_* / BUILD_EXIT / COMPILE_SMOKE_EXIT / NEIGHBOR_PASS / R4_OK
#
# 修前基点：PRE_REF = 本单**最早** `fix(issue-3136)` 提交的父提交（即 R1 审计时被
#   打回的原始实现；后续轮次的修复提交不得改变这个红样基点，否则 r1 的红样会变成绿样）。
#   FIX_REF = 最新 `fix(issue-3136)` 提交（provenance 归属）。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact（其余行未落盘时对账必然 FAIL，属预期）。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例 + `-run '^$'` 编译冒烟。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），脚本不写死主机名；数据库不可达时
#   `go test` 直接非 0（禁 skip），不静默判绿。
#
# 产物生成顺序：`verify_lib_finish` 对账**全部**合同行，兄弟产物未落盘时本行末行
#   必然 `RESULT: FAIL`（预期）。推荐顺序 r1 → r2 → r3 → r4，然后再跑一遍（幂等）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3136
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
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log -1 --format=%H -- backend/handlers/merchant_member.go 2>/dev/null || true)"
fi
export FIX_REF="${FIX_REF:-HEAD}"

if [ -z "${PRE_REF:-}" ]; then
  FIX_BASE="$(git log --format=%H --grep="^fix(issue-$ISSUE)" 2>/dev/null | tail -n 1)"
  if [ -n "${FIX_BASE:-}" ] && git rev-parse --verify "${FIX_BASE}^" >/dev/null 2>&1; then
    PRE_REF="$(git rev-parse "${FIX_BASE}^")"
  elif git rev-parse --verify "${FIX_REF}^" >/dev/null 2>&1; then
    PRE_REF="$(git rev-parse "${FIX_REF}^")"
  else
    PRE_REF="$FIX_REF"
  fi
fi
export PRE_REF

# 一次性测试库（与 #3061/#3091/#3126 同口径的 15433 实例），绝不连开发库。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3136 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3136 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# expect NAME WANT ACTUAL — 记录一行可读的比对结论（不产生 token）。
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

run_go_test() { # <label> <run-regex> <logfile> [extra go test args...]
  local label="$1" selector="$2" log="$3"
  shift 3
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$selector" -count=1 -v "$@"
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -12
  return $rc
}

case "$MODE" in
  r1)
    ARTIFACT="$OUT_DIR/R1-add-admin-redgreen.txt"
    test_db_env
    info "PRE_REF=$PRE_REF FIX_REF=$(git rev-parse "$FIX_REF")"

    # --- 修前红样：只把 handler 换回 <FIX_REF>^（测试与 iam_client 保持修后版本）。
    mkdir -p "$WORK/pre/backend/handlers"
    if ! git show "${PRE_REF}:backend/handlers/merchant_member.go" > "$WORK/pre/backend/handlers/merchant_member.go" 2>/dev/null; then
      echo "ERROR: cannot read ${PRE_REF}:backend/handlers/merchant_member.go" >&2
      MODE_FAIL=1
    else
      printf '{"Replace":{"%s":"%s"}}' \
        "$REPO/backend/handlers/merchant_member.go" \
        "$WORK/pre/backend/handlers/merchant_member.go" > "$WORK/overlay.json"
      run_go_test "PRETEST" '^TestMerchantAddMemberAnchor3136$' "$WORK/red.log" \
        -overlay "$WORK/overlay.json" || true
    fi
    RED_STATUS="$(pick ADD_STATUS "$WORK/red.log.clean" -1)"
    RED_CODE="$(pick ADD_CODE "$WORK/red.log.clean" -1)"
    RED_MEMBERS="$(pick MEMBERS "$WORK/red.log.clean" -1)"

    # --- 修后绿样（同一用例，同一夹具）。
    run_go_test "GREENTEST" '^TestMerchantAddMemberAnchor3136$' "$WORK/green.log"; GREEN_RC=$?
    GREEN_STATUS="$(pick ADD_STATUS "$WORK/green.log.clean" -1)"
    GREEN_CODE="$(pick ADD_CODE "$WORK/green.log.clean" -1)"
    GREEN_MEMBERS="$(pick MEMBERS "$WORK/green.log.clean" -1)"
    GREEN_MEMBER_ANCHOR="$(pick MEMBER_ANCHOR_OK "$WORK/green.log.clean" -1)"
    GREEN_USER_ANCHOR="$(pick USER_ANCHOR_OK "$WORK/green.log.clean" -1)"
    GREEN_ADMIN_UID="$(pick ADMIN_UID_UNCHANGED "$WORK/green.log.clean" -1)"
    GREEN_BIND_ORG="$(pick IAM_BIND_ORG_OK "$WORK/green.log.clean" -1)"

    R1_OK=1
    check RED_ADD_STATUS 409 "$RED_STATUS" || R1_OK=0
    check RED_ADD_CODE 40911 "$RED_CODE" || R1_OK=0
    check RED_MEMBERS 0 "$RED_MEMBERS" || R1_OK=0
    check GREEN_ADD_STATUS 201 "$GREEN_STATUS" || R1_OK=0
    check GREEN_ADD_CODE 20100 "$GREEN_CODE" || R1_OK=0
    check GREEN_MEMBERS 1 "$GREEN_MEMBERS" || R1_OK=0
    check GREEN_MEMBER_ANCHOR_OK 1 "$GREEN_MEMBER_ANCHOR" || R1_OK=0
    check GREEN_USER_ANCHOR_OK 1 "$GREEN_USER_ANCHOR" || R1_OK=0
    check GREEN_ADMIN_UID_UNCHANGED 1 "$GREEN_ADMIN_UID" || R1_OK=0
    check GREEN_IAM_BIND_ORG_OK 1 "$GREEN_BIND_ORG" || R1_OK=0
    [ "$GREEN_RC" = "0" ] || { info "MISMATCH green go test exit=$GREEN_RC"; R1_OK=0; }

    emit RED_ADD_STATUS "$RED_STATUS"
    emit RED_ADD_CODE "$RED_CODE"
    emit RED_MEMBERS "$RED_MEMBERS"
    emit GREEN_ADD_STATUS "$GREEN_STATUS"
    emit GREEN_ADD_CODE "$GREEN_CODE"
    emit GREEN_MEMBERS "$GREEN_MEMBERS"
    emit GREEN_MEMBER_ANCHOR_OK "$GREEN_MEMBER_ANCHOR"
    emit GREEN_USER_ANCHOR_OK "$GREEN_USER_ANCHOR"
    emit GREEN_ADMIN_UID_UNCHANGED "$GREEN_ADMIN_UID"
    emit GREEN_IAM_BIND_ORG_OK "$GREEN_BIND_ORG"
    emit R1_OK "$R1_OK"
    [ "$R1_OK" = "1" ] || MODE_FAIL=1
    ;;

  r2)
    ARTIFACT="$OUT_DIR/R2-retry-idempotent.txt"
    test_db_env
    run_go_test "GOTEST" '^TestMerchantAddMemberRetry3136$' "$WORK/r2.log"; RC=$?
    FIRST_STATUS="$(pick FIRST_STATUS "$WORK/r2.log.clean")"
    FIRST_MEMBERS="$(pick FIRST_MEMBERS "$WORK/r2.log.clean")"
    RETRY_STATUS="$(pick RETRY_STATUS "$WORK/r2.log.clean")"
    RETRY_CODE="$(pick RETRY_CODE "$WORK/r2.log.clean")"
    RETRY_ALREADY="$(pick RETRY_ALREADY_MEMBER "$WORK/r2.log.clean")"
    RETRY_MEMBERS="$(pick RETRY_MEMBERS "$WORK/r2.log.clean")"
    RETRY_DUP="$(pick RETRY_DUP_ROWS "$WORK/r2.log.clean")"
    RETRY_CREATES="$(pick RETRY_IAM_CREATE_CALLS "$WORK/r2.log.clean")"
    RETRY_PAGES="$(pick RETRY_LIST_PAGES "$WORK/r2.log.clean")"

    R2_OK=1
    check FIRST_STATUS 201 "$FIRST_STATUS" || R2_OK=0
    check FIRST_MEMBERS 1 "$FIRST_MEMBERS" || R2_OK=0
    check RETRY_STATUS 201 "$RETRY_STATUS" || R2_OK=0
    check RETRY_CODE 20100 "$RETRY_CODE" || R2_OK=0
    check RETRY_ALREADY_MEMBER 1 "$RETRY_ALREADY" || R2_OK=0
    check RETRY_MEMBERS 1 "$RETRY_MEMBERS" || R2_OK=0
    check RETRY_DUP_ROWS 0 "$RETRY_DUP" || R2_OK=0
    check RETRY_IAM_CREATE_CALLS 1 "$RETRY_CREATES" || R2_OK=0
    check RETRY_LIST_PAGES 2 "$RETRY_PAGES" || R2_OK=0
    [ "$RC" = "0" ] || { info "MISMATCH go test exit=$RC"; R2_OK=0; }

    emit FIRST_STATUS "$FIRST_STATUS"
    emit FIRST_MEMBERS "$FIRST_MEMBERS"
    emit RETRY_STATUS "$RETRY_STATUS"
    emit RETRY_CODE "$RETRY_CODE"
    emit RETRY_ALREADY_MEMBER "$RETRY_ALREADY"
    emit RETRY_MEMBERS "$RETRY_MEMBERS"
    emit RETRY_DUP_ROWS "$RETRY_DUP"
    emit RETRY_IAM_CREATE_CALLS "$RETRY_CREATES"
    emit RETRY_LIST_PAGES "$RETRY_PAGES"
    emit R2_OK "$R2_OK"
    [ "$R2_OK" = "1" ] || MODE_FAIL=1
    ;;

  r3)
    ARTIFACT="$OUT_DIR/R3-scope-conflict-resume.txt"
    test_db_env
    # R1 审计 Bug 1/Bug 2 的回归落在同一文件的三个用例上：
    #   TestMerchantAddMemberScope3136      —— 归属/冲突/续做
    #   TestMerchantAddMemberResumeScope3136 —— 同租户其它 org 账号不得静默续做（Bug 1）
    #   TestMerchantAddMemberCorruptIAM3136 —— 损坏信封 WARN + 409 重扫类型化冲突（Bug 2）
    run_go_test "GOTEST" '^(TestMerchantAddMemberScope3136|TestMerchantAddMemberResumeScope3136|TestMerchantAddMemberCorruptIAM3136)$' "$WORK/r3.log"; RC=$?
    OTHER_STATUS="$(pick OTHER_MERCHANT_STATUS "$WORK/r3.log.clean")"
    OTHER_CODE="$(pick OTHER_MERCHANT_CODE "$WORK/r3.log.clean")"
    OTHER_INVITE="$(pick OTHER_MERCHANT_NEED_INVITE "$WORK/r3.log.clean")"
    OTHER_MEMBERS="$(pick OTHER_MERCHANT_MEMBERS "$WORK/r3.log.clean")"
    OTHER_WRITES="$(pick OTHER_MERCHANT_IAM_WRITES "$WORK/r3.log.clean")"
    CONF_STATUS="$(pick ACCOUNT_CONFLICT_STATUS "$WORK/r3.log.clean")"
    CONF_CODE="$(pick ACCOUNT_CONFLICT_CODE "$WORK/r3.log.clean")"
    CONF_SAME="$(pick ACCOUNT_CONFLICT_SAME_MERCHANT "$WORK/r3.log.clean")"
    CONF_MEMBERS="$(pick ACCOUNT_CONFLICT_MEMBERS "$WORK/r3.log.clean")"
    RESUME_STATUS="$(pick RESUME_STATUS "$WORK/r3.log.clean")"
    RESUME_CODE="$(pick RESUME_CODE "$WORK/r3.log.clean")"
    RESUME_MEMBERS="$(pick RESUME_MEMBERS "$WORK/r3.log.clean")"
    RESUME_ACTIVE="$(pick RESUME_USER_ACTIVE "$WORK/r3.log.clean")"
    PEER_STATUS="$(pick TENANT_PEER_STATUS "$WORK/r3.log.clean")"
    PEER_CODE="$(pick TENANT_PEER_CODE "$WORK/r3.log.clean")"
    PEER_SAME="$(pick TENANT_PEER_SAME_MERCHANT "$WORK/r3.log.clean")"
    PEER_MEMBERS="$(pick TENANT_PEER_MEMBERS "$WORK/r3.log.clean")"
    PEER_WRITES="$(pick TENANT_PEER_IAM_WRITES "$WORK/r3.log.clean")"
    PEER_UNTOUCHED="$(pick TENANT_PEER_LOCAL_UNTOUCHED "$WORK/r3.log.clean")"
    CORRUPT_STATUS="$(pick CORRUPT_ENVELOPE_STATUS "$WORK/r3.log.clean")"
    CORRUPT_CODE="$(pick CORRUPT_ENVELOPE_CODE "$WORK/r3.log.clean")"
    CORRUPT_WARN="$(pick CORRUPT_ENVELOPE_WARN "$WORK/r3.log.clean")"
    CORRUPT_MEMBERS="$(pick CORRUPT_ENVELOPE_MEMBERS "$WORK/r3.log.clean")"
    RESCAN_STATUS="$(pick RESCAN_STATUS "$WORK/r3.log.clean")"
    RESCAN_CODE="$(pick RESCAN_CODE "$WORK/r3.log.clean")"
    RESCAN_SAME="$(pick RESCAN_SAME_MERCHANT "$WORK/r3.log.clean")"
    RESCAN_CREATES="$(pick RESCAN_CREATE_CALLS "$WORK/r3.log.clean")"
    RESCAN_MEMBERS="$(pick RESCAN_MEMBERS "$WORK/r3.log.clean")"

    R3_OK=1
    check OTHER_MERCHANT_STATUS 409 "$OTHER_STATUS" || R3_OK=0
    check OTHER_MERCHANT_CODE 40911 "$OTHER_CODE" || R3_OK=0
    check OTHER_MERCHANT_NEED_INVITE 1 "$OTHER_INVITE" || R3_OK=0
    check OTHER_MERCHANT_MEMBERS 0 "$OTHER_MEMBERS" || R3_OK=0
    check OTHER_MERCHANT_IAM_WRITES 0 "$OTHER_WRITES" || R3_OK=0
    check ACCOUNT_CONFLICT_STATUS 409 "$CONF_STATUS" || R3_OK=0
    check ACCOUNT_CONFLICT_CODE 40901 "$CONF_CODE" || R3_OK=0
    check ACCOUNT_CONFLICT_SAME_MERCHANT 0 "$CONF_SAME" || R3_OK=0
    check ACCOUNT_CONFLICT_MEMBERS 0 "$CONF_MEMBERS" || R3_OK=0
    check RESUME_STATUS 201 "$RESUME_STATUS" || R3_OK=0
    check RESUME_CODE 20100 "$RESUME_CODE" || R3_OK=0
    check RESUME_MEMBERS 1 "$RESUME_MEMBERS" || R3_OK=0
    check RESUME_USER_ACTIVE 1 "$RESUME_ACTIVE" || R3_OK=0
    check TENANT_PEER_STATUS 409 "$PEER_STATUS" || R3_OK=0
    check TENANT_PEER_CODE 40901 "$PEER_CODE" || R3_OK=0
    check TENANT_PEER_SAME_MERCHANT 0 "$PEER_SAME" || R3_OK=0
    check TENANT_PEER_MEMBERS 0 "$PEER_MEMBERS" || R3_OK=0
    check TENANT_PEER_IAM_WRITES 0 "$PEER_WRITES" || R3_OK=0
    check TENANT_PEER_LOCAL_UNTOUCHED 1 "$PEER_UNTOUCHED" || R3_OK=0
    check CORRUPT_ENVELOPE_STATUS 201 "$CORRUPT_STATUS" || R3_OK=0
    check CORRUPT_ENVELOPE_CODE 20100 "$CORRUPT_CODE" || R3_OK=0
    check CORRUPT_ENVELOPE_WARN 1 "$CORRUPT_WARN" || R3_OK=0
    check CORRUPT_ENVELOPE_MEMBERS 1 "$CORRUPT_MEMBERS" || R3_OK=0
    check RESCAN_STATUS 409 "$RESCAN_STATUS" || R3_OK=0
    check RESCAN_CODE 40901 "$RESCAN_CODE" || R3_OK=0
    check RESCAN_SAME_MERCHANT 0 "$RESCAN_SAME" || R3_OK=0
    check RESCAN_CREATE_CALLS 1 "$RESCAN_CREATES" || R3_OK=0
    check RESCAN_MEMBERS 0 "$RESCAN_MEMBERS" || R3_OK=0
    [ "$RC" = "0" ] || { info "MISMATCH go test exit=$RC"; R3_OK=0; }

    emit OTHER_MERCHANT_STATUS "$OTHER_STATUS"
    emit OTHER_MERCHANT_CODE "$OTHER_CODE"
    emit OTHER_MERCHANT_NEED_INVITE "$OTHER_INVITE"
    emit OTHER_MERCHANT_MEMBERS "$OTHER_MEMBERS"
    emit OTHER_MERCHANT_IAM_WRITES "$OTHER_WRITES"
    emit ACCOUNT_CONFLICT_STATUS "$CONF_STATUS"
    emit ACCOUNT_CONFLICT_CODE "$CONF_CODE"
    emit ACCOUNT_CONFLICT_SAME_MERCHANT "$CONF_SAME"
    emit ACCOUNT_CONFLICT_MEMBERS "$CONF_MEMBERS"
    emit RESUME_STATUS "$RESUME_STATUS"
    emit RESUME_CODE "$RESUME_CODE"
    emit RESUME_MEMBERS "$RESUME_MEMBERS"
    emit RESUME_USER_ACTIVE "$RESUME_ACTIVE"
    emit TENANT_PEER_STATUS "$PEER_STATUS"
    emit TENANT_PEER_CODE "$PEER_CODE"
    emit TENANT_PEER_SAME_MERCHANT "$PEER_SAME"
    emit TENANT_PEER_MEMBERS "$PEER_MEMBERS"
    emit TENANT_PEER_IAM_WRITES "$PEER_WRITES"
    emit TENANT_PEER_LOCAL_UNTOUCHED "$PEER_UNTOUCHED"
    emit CORRUPT_ENVELOPE_STATUS "$CORRUPT_STATUS"
    emit CORRUPT_ENVELOPE_CODE "$CORRUPT_CODE"
    emit CORRUPT_ENVELOPE_WARN "$CORRUPT_WARN"
    emit CORRUPT_ENVELOPE_MEMBERS "$CORRUPT_MEMBERS"
    emit RESCAN_STATUS "$RESCAN_STATUS"
    emit RESCAN_CODE "$RESCAN_CODE"
    emit RESCAN_SAME_MERCHANT "$RESCAN_SAME"
    emit RESCAN_CREATE_CALLS "$RESCAN_CREATES"
    emit RESCAN_MEMBERS "$RESCAN_MEMBERS"
    emit R3_OK "$R3_OK"
    [ "$R3_OK" = "1" ] || MODE_FAIL=1
    ;;

  r4)
    ARTIFACT="$OUT_DIR/R4-failure-semantics.txt"
    test_db_env
    run_go_test "GOTEST" '^TestMerchantAddMemberFailure3136$' "$WORK/r4.log"; RC=$?
    ALLFAIL_STATUS="$(pick ALLFAIL_STATUS "$WORK/r4.log.clean")"
    ALLFAIL_CODE="$(pick ALLFAIL_CODE "$WORK/r4.log.clean")"
    ALLFAIL_CJK="$(pick ALLFAIL_MSG_CJK "$WORK/r4.log.clean")"
    ALLFAIL_BIND="$(pick ALLFAIL_BIND_ERRORS_FIELD "$WORK/r4.log.clean")"
    ALLFAIL_MEMBERS="$(pick ALLFAIL_MEMBERS "$WORK/r4.log.clean")"
    PARTIAL_STATUS="$(pick PARTIAL_STATUS "$WORK/r4.log.clean")"
    PARTIAL_CODE="$(pick PARTIAL_CODE "$WORK/r4.log.clean")"
    PARTIAL_DIRECT="$(pick PARTIAL_DIRECT "$WORK/r4.log.clean")"
    PARTIAL_BIND="$(pick PARTIAL_BIND_ERRORS "$WORK/r4.log.clean")"
    PARTIAL_MEMBERS="$(pick PARTIAL_MEMBERS "$WORK/r4.log.clean")"

    (
      cd "$REPO/backend" || exit 2
      heavy go build ./...
    ) > "$WORK/build.log" 2>&1
    BUILD_EXIT=$?
    strip_ansi "$WORK/build.log" | tail -8 | sed 's/^/# BUILD /' | tee -a "$BODY"
    if [ "$BUILD_EXIT" -ne 0 ]; then
      strip_ansi "$WORK/build.log" | tail -30 >&2
    fi

    (
      cd "$REPO/backend" || exit 2
      heavy go test ./handlers ./services -run '^$' -count=1
    ) > "$WORK/smoke.log" 2>&1
    COMPILE_SMOKE_EXIT=$?
    strip_ansi "$WORK/smoke.log" | grep -E '^(FAIL|ok|---|# )' | tail -8 | sed 's/^/# SMOKE /' | tee -a "$BODY"
    if [ "$COMPILE_SMOKE_EXIT" -ne 0 ]; then
      strip_ansi "$WORK/smoke.log" | tail -30 >&2
    fi

    NEIGHBOR_RE='^(TestMerchantMembers_ListAnchoredToMerchantOrg_2274|TestMerchantMembers_AddAnchoredToMerchantOrg_2274|TestMerchantAddMemberCrossTenantBlocked_2428|TestSiteAddMemberCrossTenantBlocked_2428)$'
    run_go_test "NEIGHBOR" "$NEIGHBOR_RE" "$WORK/neighbor.log"; NEIGHBOR_RC=$?
    NEIGHBOR_PASS="$(grep -oE '^--- PASS: [A-Za-z0-9_]+' "$WORK/neighbor.log.clean" 2>/dev/null \
      | sed 's/^--- PASS: //' | sort -u | grep -c . || true)"
    NEIGHBOR_PASS="${NEIGHBOR_PASS:-0}"

    R4_OK=1
    check ALLFAIL_STATUS 502 "$ALLFAIL_STATUS" || R4_OK=0
    check ALLFAIL_CODE 50000 "$ALLFAIL_CODE" || R4_OK=0
    check ALLFAIL_MSG_CJK 1 "$ALLFAIL_CJK" || R4_OK=0
    check ALLFAIL_BIND_ERRORS_FIELD 0 "$ALLFAIL_BIND" || R4_OK=0
    check ALLFAIL_MEMBERS 0 "$ALLFAIL_MEMBERS" || R4_OK=0
    check PARTIAL_STATUS 201 "$PARTIAL_STATUS" || R4_OK=0
    check PARTIAL_CODE 20100 "$PARTIAL_CODE" || R4_OK=0
    check PARTIAL_DIRECT 1 "$PARTIAL_DIRECT" || R4_OK=0
    check PARTIAL_BIND_ERRORS 1 "$PARTIAL_BIND" || R4_OK=0
    check PARTIAL_MEMBERS 1 "$PARTIAL_MEMBERS" || R4_OK=0
    check BUILD_EXIT 0 "$BUILD_EXIT" || R4_OK=0
    check COMPILE_SMOKE_EXIT 0 "$COMPILE_SMOKE_EXIT" || R4_OK=0
    check NEIGHBOR_PASS 4 "$NEIGHBOR_PASS" || R4_OK=0
    [ "$RC" = "0" ] || { info "MISMATCH go test exit=$RC"; R4_OK=0; }
    [ "$NEIGHBOR_RC" = "0" ] || { info "MISMATCH neighbor go test exit=$NEIGHBOR_RC"; R4_OK=0; }

    emit ALLFAIL_STATUS "$ALLFAIL_STATUS"
    emit ALLFAIL_CODE "$ALLFAIL_CODE"
    emit ALLFAIL_MSG_CJK "$ALLFAIL_CJK"
    emit ALLFAIL_BIND_ERRORS_FIELD "$ALLFAIL_BIND"
    emit ALLFAIL_MEMBERS "$ALLFAIL_MEMBERS"
    emit PARTIAL_STATUS "$PARTIAL_STATUS"
    emit PARTIAL_CODE "$PARTIAL_CODE"
    emit PARTIAL_DIRECT "$PARTIAL_DIRECT"
    emit PARTIAL_BIND_ERRORS "$PARTIAL_BIND"
    emit PARTIAL_MEMBERS "$PARTIAL_MEMBERS"
    emit BUILD_EXIT "$BUILD_EXIT"
    emit COMPILE_SMOKE_EXIT "$COMPILE_SMOKE_EXIT"
    emit NEIGHBOR_PASS "$NEIGHBOR_PASS"
    emit R4_OK "$R4_OK"
    [ "$R4_OK" = "1" ] || MODE_FAIL=1
    ;;
esac

# --- 写 artifact：首行 provenance + 合同 token 行，末行由对账结果决定 ---
mkdir -p "$OUT_DIR"
if [ "${MODE_FAIL:-0}" = "1" ]; then
  {
    cat "$PROVENANCE"
    cat "$BODY"
    printf 'RESULT: FAIL\n'
  } > "$ARTIFACT"
  echo "ERROR: $MODE 的机器断言未通过（见上方对应行）" >&2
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
exit "$FINISH_RC"
