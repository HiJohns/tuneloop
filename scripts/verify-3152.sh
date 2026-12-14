#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3152.sh — evidence runner for #3152
#   网点 / 中转网点成员创建「重复添加已是成员」仍 400（与商户 already_member
#   幂等口径不一致，#3139 D8 显式排除的缺口）
#
# 用法：bash scripts/verify-3152.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3152/R1-site-idempotent-redgreen.txt
#       同一用例（TestSiteAddMemberAlreadyMember3152）在**修前 core**
#       （`-overlay` 换回 BASE_REF 的 site_member_common.go）与**修后 core**各跑一次：
#       修前重试 400/40001 且无 already_member；修后首次 201/20100（条目不带
#       already_member/message），重试 201/20100 + already_member + 中文 message +
#       成员行 1 + bind 调用 1 + 角色保持，异角色重试同样幂等且不改角色。
#       → RED_SITE_STATUS / RED_SITE_CODE / RED_SITE_ALREADY
#         / GREEN_SITE_FIRST_STATUS / GREEN_SITE_FIRST_CODE / GREEN_SITE_FIRST_ALREADY_FIELD
#         / GREEN_SITE_STATUS / GREEN_SITE_CODE / GREEN_SITE_ALREADY / GREEN_SITE_MSG_CJK
#         / GREEN_SITE_MEMBER_ROWS / GREEN_SITE_BIND_CALLS / GREEN_SITE_ROLE_KEPT
#         / GREEN_SITE_ROLE_DIFF_STATUS / GREEN_SITE_ROLE_DIFF_ALREADY
#         / GREEN_SITE_ROLE_DIFF_ROLE_KEPT / R1_OK
#   r2  docs/evidence/3152/R2-transit-idempotent.txt
#       中转入口（同一 overlay）修前 400/40002，修后首次 200/20000 且重试同样
#       200/20000 + already_member + 中文 message（成功码不变）。
#       → RED_TRANSIT_STATUS / RED_TRANSIT_CODE / GREEN_TRANSIT_FIRST_STATUS
#         / GREEN_TRANSIT_FIRST_CODE / GREEN_TRANSIT_FIRST_ALREADY_FIELD
#         / GREEN_TRANSIT_STATUS / GREEN_TRANSIT_CODE / GREEN_TRANSIT_ALREADY
#         / GREEN_TRANSIT_MSG_CJK / GREEN_TRANSIT_MEMBER_ROWS / GREEN_TRANSIT_BIND_CALLS
#         / GREEN_TRANSIT_ROLE_KEPT / GREEN_TRANSIT_ROLE_DIFF_STATUS
#         / GREEN_TRANSIT_ROLE_DIFF_ROLE_KEPT / R2_OK
#   r3  docs/evidence/3152/R3-merchant-symmetry-invalid.txt
#       商户入口条目补中文 message（already_member 与 201/20100 不变）+ 三端点
#       「无可识别条目」仍 400（site 40001 / transit 40002，不得被幂等吞成 2xx）。
#       → MERCHANT_FIRST_STATUS / MERCHANT_FIRST_CODE / MERCHANT_FIRST_ALREADY_FIELD
#         / MERCHANT_RETRY_STATUS / MERCHANT_RETRY_CODE / MERCHANT_ALREADY
#         / MERCHANT_MSG_CJK / MERCHANT_MEMBER_ROWS / MERCHANT_ROLE_KEPT
#         / INVALID_SITE_STATUS / INVALID_SITE_CODE / INVALID_TRANSIT_STATUS
#         / INVALID_TRANSIT_CODE / R3_OK
#   r4  docs/evidence/3152/R4-build-neighbors-parity.txt
#       `go build ./...`（backend）+ 编译冒烟 + 邻居 6 例 + 三端点中文提示字面量计数。
#       → BUILD_EXIT / COMPILE_SMOKE_EXIT / NEIGHBOR_TOTAL / NEIGHBOR_PASS
#         / PARITY_ALREADY_CN_MSGS / R4_OK
#   r5  docs/evidence/3152/R5-doc-contract.txt
#       文档契约闸（docs/spec/api/api.md）：幂等段含 already_member 与三端点路径、
#       旧口径串 0 次、商户 directly_added 行含 message。
#       → DOC_UNIFIED_IDEMPOTENT / DOC_OLD_400_LINE_REMAINS
#         / DOC_MERCHANT_DIRECT_ADDED_MSG / R5_OK
#
# 修前基点：BASE_REF = 本单**最早** `fix(issue-3152)` 提交的父提交（不存在时取
#   FIX_REF）；FIX_REF = 最新 `fix(issue-3152)` 提交（provenance 归属）。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact（兄弟行未落盘时对账必然 FAIL，属预期）。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例 + `-run '^$'` 编译冒烟。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），脚本不写死主机名；数据库不可达时
#   `go test` 直接非 0（禁 skip），不静默判绿。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3152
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
FIX_COMMIT_PIN="d82cb5d38520bd8bbfef372169f4366649ad2088"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

if [ -z "${BASE_REF:-}" ]; then
  FIX_FIRST_PIN="d82cb5d38520bd8bbfef372169f4366649ad2088"
  FIRST_FIX="${FIRST_FIX:-$FIX_FIRST_PIN}"
  if [ -n "${FIRST_FIX:-}" ] && git rev-parse --verify "${FIRST_FIX}^" >/dev/null 2>&1; then
    BASE_REF="$(git rev-parse "${FIRST_FIX}^")"
  else
    BASE_REF="$FIX_REF"
  fi
fi
export BASE_REF

# 一次性测试库（与 #3136/#3139 同口径的 15433 实例），绝不连开发库。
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

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**
# 改动（与 #3139 同口径），否则 P4 在 gate 内重跑上一个模式会把下一个模式判成 dirty。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3152 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3152 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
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

# overlay_product <rel-path> <pre-copy> <overlay-json> — 只替换声明的产品文件。
overlay_product() {
  local rel="$1" copy="$2" out="$3"
  mkdir -p "$(dirname "$copy")"
  if ! git show "${BASE_REF}:${rel}" > "$copy" 2>/dev/null; then
    echo "ERROR: cannot read ${BASE_REF}:${rel}" >&2
    return 1
  fi
  printf '{"Replace":{"%s":"%s"}}' "$REPO/$rel" "$copy" > "$out"
}

case "$MODE" in
  r1)
    ARTIFACT="$OUT_DIR/R1-site-idempotent-redgreen.txt"
    test_db_env
    info "BASE_REF=$BASE_REF FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3152 ID1：网点入口「已是本网点成员」= 幂等成功（红→绿）"

    # --- 修前红样：只把 site_member_common.go 换回 BASE_REF（测试文件保持工作树版本）。
    RED_RC=0
    if overlay_product "backend/handlers/site_member_common.go" \
        "$WORK/pre/handlers/site_member_common.go" "$WORK/overlay-core.json"; then
      run_go_test "PRETEST" '^TestSiteAddMemberAlreadyMember3152$' "$WORK/red.log" \
        -overlay "$WORK/overlay-core.json" || RED_RC=$?
    else
      MODE_FAIL=1
    fi
    RED_STATUS="$(pick SITE_RETRY_STATUS "$WORK/red.log.clean")"
    RED_CODE="$(pick SITE_RETRY_CODE "$WORK/red.log.clean")"
    RED_ALREADY="$(pick SITE_ALREADY "$WORK/red.log.clean")"
    info "RED run exit=$RED_RC（红样允许非 0：require 必然失败）"

    # --- 修后绿样（同一用例，同一夹具）。
    run_go_test "GREENTEST" '^TestSiteAddMemberAlreadyMember3152$' "$WORK/green.log"; GREEN_RC=$?
    GREEN_FIRST_STATUS="$(pick SITE_FIRST_STATUS "$WORK/green.log.clean")"
    GREEN_FIRST_CODE="$(pick SITE_FIRST_CODE "$WORK/green.log.clean")"
    GREEN_FIRST_ALREADY="$(pick SITE_FIRST_ALREADY_FIELD "$WORK/green.log.clean")"
    GREEN_STATUS="$(pick SITE_RETRY_STATUS "$WORK/green.log.clean")"
    GREEN_CODE="$(pick SITE_RETRY_CODE "$WORK/green.log.clean")"
    GREEN_ALREADY="$(pick SITE_ALREADY "$WORK/green.log.clean")"
    GREEN_MSG="$(pick SITE_MSG_CJK "$WORK/green.log.clean")"
    GREEN_ROWS="$(pick SITE_MEMBER_ROWS "$WORK/green.log.clean")"
    GREEN_BINDS="$(pick SITE_BIND_CALLS "$WORK/green.log.clean")"
    GREEN_ROLE="$(pick SITE_ROLE_KEPT "$WORK/green.log.clean")"
    GREEN_DIFF_STATUS="$(pick SITE_ROLE_DIFF_STATUS "$WORK/green.log.clean")"
    GREEN_DIFF_ALREADY="$(pick SITE_ROLE_DIFF_ALREADY "$WORK/green.log.clean")"
    GREEN_DIFF_ROLE="$(pick SITE_ROLE_DIFF_ROLE_KEPT "$WORK/green.log.clean")"

    R1_OK=1
    check RED_SITE_STATUS 400 "$RED_STATUS" || R1_OK=0
    check RED_SITE_CODE 40001 "$RED_CODE" || R1_OK=0
    check RED_SITE_ALREADY 0 "$RED_ALREADY" || R1_OK=0
    check GREEN_SITE_FIRST_STATUS 201 "$GREEN_FIRST_STATUS" || R1_OK=0
    check GREEN_SITE_FIRST_CODE 20100 "$GREEN_FIRST_CODE" || R1_OK=0
    check GREEN_SITE_FIRST_ALREADY_FIELD 0 "$GREEN_FIRST_ALREADY" || R1_OK=0
    check GREEN_SITE_STATUS 201 "$GREEN_STATUS" || R1_OK=0
    check GREEN_SITE_CODE 20100 "$GREEN_CODE" || R1_OK=0
    check GREEN_SITE_ALREADY 1 "$GREEN_ALREADY" || R1_OK=0
    check GREEN_SITE_MSG_CJK 1 "$GREEN_MSG" || R1_OK=0
    check GREEN_SITE_MEMBER_ROWS 1 "$GREEN_ROWS" || R1_OK=0
    check GREEN_SITE_BIND_CALLS 1 "$GREEN_BINDS" || R1_OK=0
    check GREEN_SITE_ROLE_KEPT 1 "$GREEN_ROLE" || R1_OK=0
    check GREEN_SITE_ROLE_DIFF_STATUS 201 "$GREEN_DIFF_STATUS" || R1_OK=0
    check GREEN_SITE_ROLE_DIFF_ALREADY 1 "$GREEN_DIFF_ALREADY" || R1_OK=0
    check GREEN_SITE_ROLE_DIFF_ROLE_KEPT 1 "$GREEN_DIFF_ROLE" || R1_OK=0
    [ "$GREEN_RC" = "0" ] || { info "MISMATCH green run exit=$GREEN_RC"; R1_OK=0; }

    emit RED_SITE_STATUS "$RED_STATUS"
    emit RED_SITE_CODE "$RED_CODE"
    emit RED_SITE_ALREADY "$RED_ALREADY"
    emit GREEN_SITE_FIRST_STATUS "$GREEN_FIRST_STATUS"
    emit GREEN_SITE_FIRST_CODE "$GREEN_FIRST_CODE"
    emit GREEN_SITE_FIRST_ALREADY_FIELD "$GREEN_FIRST_ALREADY"
    emit GREEN_SITE_STATUS "$GREEN_STATUS"
    emit GREEN_SITE_CODE "$GREEN_CODE"
    emit GREEN_SITE_ALREADY "$GREEN_ALREADY"
    emit GREEN_SITE_MSG_CJK "$GREEN_MSG"
    emit GREEN_SITE_MEMBER_ROWS "$GREEN_ROWS"
    emit GREEN_SITE_BIND_CALLS "$GREEN_BINDS"
    emit GREEN_SITE_ROLE_KEPT "$GREEN_ROLE"
    emit GREEN_SITE_ROLE_DIFF_STATUS "$GREEN_DIFF_STATUS"
    emit GREEN_SITE_ROLE_DIFF_ALREADY "$GREEN_DIFF_ALREADY"
    emit GREEN_SITE_ROLE_DIFF_ROLE_KEPT "$GREEN_DIFF_ROLE"
    emit R1_OK "$R1_OK"
    [ "$R1_OK" = "1" ] || MODE_FAIL=1
    ;;

  r2)
    ARTIFACT="$OUT_DIR/R2-transit-idempotent.txt"
    test_db_env
    info "BASE_REF=$BASE_REF FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3152 ID2：中转入口同源幂等（400/40002 → 200/20000），成功码不变"

    RED_RC=0
    if overlay_product "backend/handlers/site_member_common.go" \
        "$WORK/pre/handlers/site_member_common.go" "$WORK/overlay-core.json"; then
      run_go_test "PRETEST" '^TestTransitAddMemberAlreadyMember3152$' "$WORK/red.log" \
        -overlay "$WORK/overlay-core.json" || RED_RC=$?
    else
      MODE_FAIL=1
    fi
    RED_STATUS="$(pick TRANSIT_RETRY_STATUS "$WORK/red.log.clean")"
    RED_CODE="$(pick TRANSIT_RETRY_CODE "$WORK/red.log.clean")"
    info "RED run exit=$RED_RC（红样允许非 0：require 必然失败）"

    run_go_test "GREENTEST" '^TestTransitAddMemberAlreadyMember3152$' "$WORK/green.log"; GREEN_RC=$?
    GREEN_FIRST_STATUS="$(pick TRANSIT_FIRST_STATUS "$WORK/green.log.clean")"
    GREEN_FIRST_CODE="$(pick TRANSIT_FIRST_CODE "$WORK/green.log.clean")"
    GREEN_FIRST_ALREADY="$(pick TRANSIT_FIRST_ALREADY_FIELD "$WORK/green.log.clean")"
    GREEN_STATUS="$(pick TRANSIT_RETRY_STATUS "$WORK/green.log.clean")"
    GREEN_CODE="$(pick TRANSIT_RETRY_CODE "$WORK/green.log.clean")"
    GREEN_ALREADY="$(pick TRANSIT_ALREADY "$WORK/green.log.clean")"
    GREEN_MSG="$(pick TRANSIT_MSG_CJK "$WORK/green.log.clean")"
    GREEN_ROWS="$(pick TRANSIT_MEMBER_ROWS "$WORK/green.log.clean")"
    GREEN_BINDS="$(pick TRANSIT_BIND_CALLS "$WORK/green.log.clean")"
    GREEN_ROLE="$(pick TRANSIT_ROLE_KEPT "$WORK/green.log.clean")"
    GREEN_DIFF_STATUS="$(pick TRANSIT_ROLE_DIFF_STATUS "$WORK/green.log.clean")"
    GREEN_DIFF_ROLE="$(pick TRANSIT_ROLE_DIFF_ROLE_KEPT "$WORK/green.log.clean")"

    R2_OK=1
    check RED_TRANSIT_STATUS 400 "$RED_STATUS" || R2_OK=0
    check RED_TRANSIT_CODE 40002 "$RED_CODE" || R2_OK=0
    check GREEN_TRANSIT_FIRST_STATUS 200 "$GREEN_FIRST_STATUS" || R2_OK=0
    check GREEN_TRANSIT_FIRST_CODE 20000 "$GREEN_FIRST_CODE" || R2_OK=0
    check GREEN_TRANSIT_FIRST_ALREADY_FIELD 0 "$GREEN_FIRST_ALREADY" || R2_OK=0
    check GREEN_TRANSIT_STATUS 200 "$GREEN_STATUS" || R2_OK=0
    check GREEN_TRANSIT_CODE 20000 "$GREEN_CODE" || R2_OK=0
    check GREEN_TRANSIT_ALREADY 1 "$GREEN_ALREADY" || R2_OK=0
    check GREEN_TRANSIT_MSG_CJK 1 "$GREEN_MSG" || R2_OK=0
    check GREEN_TRANSIT_MEMBER_ROWS 1 "$GREEN_ROWS" || R2_OK=0
    check GREEN_TRANSIT_BIND_CALLS 1 "$GREEN_BINDS" || R2_OK=0
    check GREEN_TRANSIT_ROLE_KEPT 1 "$GREEN_ROLE" || R2_OK=0
    check GREEN_TRANSIT_ROLE_DIFF_STATUS 200 "$GREEN_DIFF_STATUS" || R2_OK=0
    check GREEN_TRANSIT_ROLE_DIFF_ROLE_KEPT 1 "$GREEN_DIFF_ROLE" || R2_OK=0
    [ "$GREEN_RC" = "0" ] || { info "MISMATCH green run exit=$GREEN_RC"; R2_OK=0; }

    emit RED_TRANSIT_STATUS "$RED_STATUS"
    emit RED_TRANSIT_CODE "$RED_CODE"
    emit GREEN_TRANSIT_FIRST_STATUS "$GREEN_FIRST_STATUS"
    emit GREEN_TRANSIT_FIRST_CODE "$GREEN_FIRST_CODE"
    emit GREEN_TRANSIT_FIRST_ALREADY_FIELD "$GREEN_FIRST_ALREADY"
    emit GREEN_TRANSIT_STATUS "$GREEN_STATUS"
    emit GREEN_TRANSIT_CODE "$GREEN_CODE"
    emit GREEN_TRANSIT_ALREADY "$GREEN_ALREADY"
    emit GREEN_TRANSIT_MSG_CJK "$GREEN_MSG"
    emit GREEN_TRANSIT_MEMBER_ROWS "$GREEN_ROWS"
    emit GREEN_TRANSIT_BIND_CALLS "$GREEN_BINDS"
    emit GREEN_TRANSIT_ROLE_KEPT "$GREEN_ROLE"
    emit GREEN_TRANSIT_ROLE_DIFF_STATUS "$GREEN_DIFF_STATUS"
    emit GREEN_TRANSIT_ROLE_DIFF_ROLE_KEPT "$GREEN_DIFF_ROLE"
    emit R2_OK "$R2_OK"
    [ "$R2_OK" = "1" ] || MODE_FAIL=1
    ;;

  r3)
    ARTIFACT="$OUT_DIR/R3-merchant-symmetry-invalid.txt"
    test_db_env
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3152 ID3 + D6：商户条目补中文提示；无可识别条目仍 400（不得被幂等吞成 2xx）"

    run_go_test "GREENTEST" \
      '^(TestMerchantAddMemberAlreadyMember3152|TestAddMemberInvalidStillFails3152)$' \
      "$WORK/green.log"; GREEN_RC=$?

    M_FIRST_STATUS="$(pick MERCHANT_FIRST_STATUS "$WORK/green.log.clean")"
    M_FIRST_CODE="$(pick MERCHANT_FIRST_CODE "$WORK/green.log.clean")"
    M_FIRST_ALREADY="$(pick MERCHANT_FIRST_ALREADY_FIELD "$WORK/green.log.clean")"
    M_RETRY_STATUS="$(pick MERCHANT_RETRY_STATUS "$WORK/green.log.clean")"
    M_RETRY_CODE="$(pick MERCHANT_RETRY_CODE "$WORK/green.log.clean")"
    M_ALREADY="$(pick MERCHANT_ALREADY "$WORK/green.log.clean")"
    M_MSG="$(pick MERCHANT_MSG_CJK "$WORK/green.log.clean")"
    M_ROWS="$(pick MERCHANT_MEMBER_ROWS "$WORK/green.log.clean")"
    M_ROLE="$(pick MERCHANT_ROLE_KEPT "$WORK/green.log.clean")"
    I_SITE_STATUS="$(pick INVALID_SITE_STATUS "$WORK/green.log.clean")"
    I_SITE_CODE="$(pick INVALID_SITE_CODE "$WORK/green.log.clean")"
    I_TRANSIT_STATUS="$(pick INVALID_TRANSIT_STATUS "$WORK/green.log.clean")"
    I_TRANSIT_CODE="$(pick INVALID_TRANSIT_CODE "$WORK/green.log.clean")"

    R3_OK=1
    check MERCHANT_FIRST_STATUS 201 "$M_FIRST_STATUS" || R3_OK=0
    check MERCHANT_FIRST_CODE 20100 "$M_FIRST_CODE" || R3_OK=0
    check MERCHANT_FIRST_ALREADY_FIELD 0 "$M_FIRST_ALREADY" || R3_OK=0
    check MERCHANT_RETRY_STATUS 201 "$M_RETRY_STATUS" || R3_OK=0
    check MERCHANT_RETRY_CODE 20100 "$M_RETRY_CODE" || R3_OK=0
    check MERCHANT_ALREADY 1 "$M_ALREADY" || R3_OK=0
    check MERCHANT_MSG_CJK 1 "$M_MSG" || R3_OK=0
    check MERCHANT_MEMBER_ROWS 1 "$M_ROWS" || R3_OK=0
    check MERCHANT_ROLE_KEPT 1 "$M_ROLE" || R3_OK=0
    check INVALID_SITE_STATUS 400 "$I_SITE_STATUS" || R3_OK=0
    check INVALID_SITE_CODE 40001 "$I_SITE_CODE" || R3_OK=0
    check INVALID_TRANSIT_STATUS 400 "$I_TRANSIT_STATUS" || R3_OK=0
    check INVALID_TRANSIT_CODE 40002 "$I_TRANSIT_CODE" || R3_OK=0
    [ "$GREEN_RC" = "0" ] || { info "MISMATCH green run exit=$GREEN_RC"; R3_OK=0; }

    emit MERCHANT_FIRST_STATUS "$M_FIRST_STATUS"
    emit MERCHANT_FIRST_CODE "$M_FIRST_CODE"
    emit MERCHANT_FIRST_ALREADY_FIELD "$M_FIRST_ALREADY"
    emit MERCHANT_RETRY_STATUS "$M_RETRY_STATUS"
    emit MERCHANT_RETRY_CODE "$M_RETRY_CODE"
    emit MERCHANT_ALREADY "$M_ALREADY"
    emit MERCHANT_MSG_CJK "$M_MSG"
    emit MERCHANT_MEMBER_ROWS "$M_ROWS"
    emit MERCHANT_ROLE_KEPT "$M_ROLE"
    emit INVALID_SITE_STATUS "$I_SITE_STATUS"
    emit INVALID_SITE_CODE "$I_SITE_CODE"
    emit INVALID_TRANSIT_STATUS "$I_TRANSIT_STATUS"
    emit INVALID_TRANSIT_CODE "$I_TRANSIT_CODE"
    emit R3_OK "$R3_OK"
    [ "$R3_OK" = "1" ] || MODE_FAIL=1
    ;;

  r4)
    ARTIFACT="$OUT_DIR/R4-build-neighbors-parity.txt"
    test_db_env
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3152 R4：编译 + 邻居回归 + 三端点「无需重复添加」文案一致性"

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
      heavy go test ./... -run '^$' -count=1
    ) > "$WORK/smoke.log" 2>&1
    COMPILE_SMOKE_EXIT=$?
    strip_ansi "$WORK/smoke.log" | grep -E '^(FAIL|ok|---)' | tail -8 | sed 's/^/# SMOKE /' | tee -a "$BODY"
    if [ "$COMPILE_SMOKE_EXIT" -ne 0 ]; then
      strip_ansi "$WORK/smoke.log" | tail -30 >&2
    fi

    NEIGHBOR_NAMES=(
      TestSiteAddMemberAllFail3139
      TestTransitAddMemberAllFail3139
      TestTransitMemberScope2552_RepeatedAddKeepsSingleRow
      TestTransitMemberScope2552_NewUserTenantIsLocal
      TestMerchantAddMemberRetry3136
      TestMerchantAddMemberFailure3136
    )
    NEIGHBOR_TOTAL="${#NEIGHBOR_NAMES[@]}"
    NEIGHBOR_RE="^($(IFS='|'; printf '%s' "${NEIGHBOR_NAMES[*]}"))$"
    run_go_test "NEIGHBOR" "$NEIGHBOR_RE" "$WORK/neighbor.log"; NEIGHBOR_RC=$?
    NEIGHBOR_PASS="$(grep -oE '^(--- PASS: )[A-Za-z0-9_]+' "$WORK/neighbor.log.clean" 2>/dev/null \
      | sed -E 's/.*--- PASS: //' | sort -u | grep -c . || true)"
    NEIGHBOR_PASS="${NEIGHBOR_PASS:-0}"
    info "NEIGHBOR run exit=$NEIGHBOR_RC"

    # 三端点「已是成员」中文提示一致性闸：非测试文件里「无需重复添加」出现次数。
    PARITY_ALREADY_CN_MSGS="$(grep -o '无需重复添加' backend/handlers/*.go 2>/dev/null \
      | grep -v '_test.go:' | grep -c . || true)"
    PARITY_ALREADY_CN_MSGS="${PARITY_ALREADY_CN_MSGS:-0}"
    info "PARITY 无需重复添加 出现次数=$PARITY_ALREADY_CN_MSGS"

    R4_OK=1
    check BUILD_EXIT 0 "$BUILD_EXIT" || R4_OK=0
    check COMPILE_SMOKE_EXIT 0 "$COMPILE_SMOKE_EXIT" || R4_OK=0
    check NEIGHBOR_TOTAL 6 "$NEIGHBOR_TOTAL" || R4_OK=0
    check NEIGHBOR_PASS 6 "$NEIGHBOR_PASS" || R4_OK=0
    check PARITY_ALREADY_CN_MSGS 3 "$PARITY_ALREADY_CN_MSGS" || R4_OK=0
    [ "$NEIGHBOR_RC" = "0" ] || { info "MISMATCH neighbor run exit=$NEIGHBOR_RC"; R4_OK=0; }

    emit BUILD_EXIT "$BUILD_EXIT"
    emit COMPILE_SMOKE_EXIT "$COMPILE_SMOKE_EXIT"
    emit NEIGHBOR_TOTAL "$NEIGHBOR_TOTAL"
    emit NEIGHBOR_PASS "$NEIGHBOR_PASS"
    emit PARITY_ALREADY_CN_MSGS "$PARITY_ALREADY_CN_MSGS"
    emit R4_OK "$R4_OK"
    [ "$R4_OK" = "1" ] || MODE_FAIL=1
    ;;

  r5)
    ARTIFACT="$OUT_DIR/R5-doc-contract.txt"
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3152 R5：docs/spec/api/api.md 契约翻转（三端点统一幂等）"

    DOC="docs/spec/api/api.md"
    IDEM_LINE="$(grep -F '幂等（已是成员，三端点统一）' "$DOC" 2>/dev/null | head -1)"
    DOC_UNIFIED=0
    if printf '%s' "$IDEM_LINE" | grep -Fq 'already_member' &&
       printf '%s' "$IDEM_LINE" | grep -Fq 'POST /api/sites/:id/members' &&
       printf '%s' "$IDEM_LINE" | grep -Fq 'POST /api/admin/transit-sites/:id/members' &&
       printf '%s' "$IDEM_LINE" | grep -Fq 'POST /api/admin/merchants/:id/members'; then
      DOC_UNIFIED=1
    fi

    DOC_OLD_REMAINS="$(grep -c -F '网点/中转入口仍为' "$DOC" 2>/dev/null || true)"
    DOC_OLD_REMAINS="${DOC_OLD_REMAINS:-0}"

    MERCHANT_ROW="$(grep -F '| directly_added | array |' "$DOC" 2>/dev/null | head -1)"
    DOC_MERCHANT_MSG=0
    if printf '%s' "$MERCHANT_ROW" | grep -Fq 'message'; then
      DOC_MERCHANT_MSG=1
    fi
    info "DOC_UNIFIED_IDEMPOTENT=$DOC_UNIFIED DOC_OLD_400_LINE_REMAINS=$DOC_OLD_REMAINS DOC_MERCHANT_DIRECT_ADDED_MSG=$DOC_MERCHANT_MSG"

    R5_OK=1
    check DOC_UNIFIED_IDEMPOTENT 1 "$DOC_UNIFIED" || R5_OK=0
    check DOC_OLD_400_LINE_REMAINS 0 "$DOC_OLD_REMAINS" || R5_OK=0
    check DOC_MERCHANT_DIRECT_ADDED_MSG 1 "$DOC_MERCHANT_MSG" || R5_OK=0

    emit DOC_UNIFIED_IDEMPOTENT "$DOC_UNIFIED"
    emit DOC_OLD_400_LINE_REMAINS "$DOC_OLD_REMAINS"
    emit DOC_MERCHANT_DIRECT_ADDED_MSG "$DOC_MERCHANT_MSG"
    emit R5_OK "$R5_OK"
    [ "$R5_OK" = "1" ] || MODE_FAIL=1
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
