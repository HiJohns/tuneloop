#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3164.sh — evidence runner for #3164
#   担保协议基座：模板管理 + 订单下载 + 签署件上传 + 审核 + 未签禁止支付/发货
#
# 用法：bash scripts/verify-3164.sh <r1|r2|r3|r4|r5|r6|r7|r9>
#   r1  docs/evidence/3164/R1-template-lifecycle.txt
#       模板生命周期与校验：草稿未启用 → 启用 → 同 scope 旧版自动停用；
#       .pdf / .exe / 超 20MB / 缺 {{order_no}} 四种坏输入全部 400 且不落库。
#   r2  docs/evidence/3164/R2-instance-render.txt
#       实例渲染确定性：占位符替换（含跨 <w:t> run 拆分）、未知 token 保留、
#       两次渲染 sha256 一致、首次下载即持久化并冻结模板版本；Rev 3：必需真值
#       （承租人/乐器/租户）缺失必须显式失败，不得静默渲染成空串。
#   r3  docs/evidence/3164/R3-upload-review.txt
#       上传/审核状态机与幂等：重复上传恒 1 行、驳回原因落库、通过后再传回
#       pending_review；越权/坏文件/超大全部显式拒绝。
#   r4  docs/evidence/3164/R4-gate.txt
#       三入口门禁：PayOrder / PrepayOrder / UpdateShipping 在未 approved 时
#       403/40330（含机器码 + 中文原因）；无模板单与取消单不拦；approved 放行；
#       Rev 3：DB 错误必须 fail-closed（三入口均非 200）。
#   r5  docs/evidence/3164/R5-pc-admin.txt
#       PC 后台接线（node --test 源码接线断言 + 注入负例）+ eslint + vite build；
#       Rev 3：签字件预览必须走鉴权下载端点，且不得出现公开直链。
#   r6  docs/evidence/3164/R6-mobile.txt
#       page-smoke render（订单详情卡片 / 签署页 / 40330 对话框）+ weapp 原生标签探针；
#       Rev 3：weapp 取图来源（相册 + 拍照）与移动端 ESLint。
#   r7  docs/evidence/3164/R7-docs.txt
#       端点登记（11 条）+ 四份核心文档断言。
#   r9  docs/evidence/3164/R9-signed-download.txt
#       签署件鉴权下载（第 11 个端点）：承租人 200 且响应头正确；他人顾客 /
#       他租户员工 / 无签署件 404；匿名 401；载荷无公开直链。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact（其余行未落盘时对账必然 FAIL，属预期）。
#   * 重命令（go test / npm build）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例 + `-run '^$'` 编译冒烟。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），脚本不写死主机名；数据库不可达时
#   `go test` 直接非 0（禁 skip），不静默判绿。
#
# 产物生成顺序：`verify_lib_finish` 对账**全部**合同行，兄弟产物未落盘时本行末行
#   必然 `RESULT: FAIL`（预期）。推荐顺序 r1 → r7，然后再跑一遍（幂等）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r9) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3164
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

# 一次性测试库（与 #3136/#3139/#3152 同口径的 15433 实例），绝不连开发库。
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

# Node 22 是 Taro v4 的构建前提（v24 会 module is not defined）。
node_env() {
  if [ -s "$HOME/.nvm/nvm.sh" ]; then
    # shellcheck disable=SC1090
    . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
    nvm use 22 >/dev/null 2>&1 || true
  fi
  node -v 2>/dev/null || true
}

WORK_BASE="${WORK_BASE:-$REPO/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY="$WORK/body.txt"
: > "$BODY"

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**
# 改动（与 #3136/#3139 同口径）。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3164 NAME=<int>`
# （PC 接线用例同格式；移动端 page-smoke 输出裸 `NAME=` 作为兜底）。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#$ISSUE ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  if [ -z "$value" ]; then
    value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  fi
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

run_go_test() { # <label> <pkg> <run-regex> <logfile>
  local label="$1" pkg="$2" selector="$3" log="$4"
  (
    cd "$REPO/backend" || exit 2
    heavy go test "$pkg" -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -8
  return $rc
}

case "$MODE" in
  r1)
    ARTIFACT="$OUT_DIR/R1-template-lifecycle.txt"
    test_db_env
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3164 R1：模板草稿/启用/停旧 + 四类坏输入显式拒绝且不落库"
    run_go_test "TEST" ./handlers '^TestAgreementTemplateLifecycle3164$' "$WORK/r1.log"; RC=$?
    L="$WORK/r1.log.clean"
    DRAFT_DISABLED="$(pick R1_DRAFT_DISABLED "$L")"
    ENABLE_VERSION="$(pick R1_ENABLE_VERSION "$L")"
    ENABLE_DISABLES_PREV="$(pick R1_ENABLE_DISABLES_PREV "$L")"
    ACTIVE_COUNT="$(pick R1_ACTIVE_COUNT "$L")"
    REJECT_PDF="$(pick R1_REJECT_PDF "$L")"
    REJECT_EXE="$(pick R1_REJECT_EXE "$L")"
    REJECT_OVERSIZE="$(pick R1_REJECT_OVERSIZE "$L")"
    REJECT_NO_TOKEN="$(pick R1_REJECT_NO_TOKEN "$L")"
    [ "$RC" = "0" ] || { info "MISMATCH go test exit=$RC"; MODE_FAIL=1; }

    R1_OK=1
    check R1_DRAFT_DISABLED 1 "$DRAFT_DISABLED" || R1_OK=0
    check R1_ENABLE_VERSION 1 "$ENABLE_VERSION" || R1_OK=0
    check R1_ENABLE_DISABLES_PREV 1 "$ENABLE_DISABLES_PREV" || R1_OK=0
    check R1_ACTIVE_COUNT 1 "$ACTIVE_COUNT" || R1_OK=0
    check R1_REJECT_PDF 400 "$REJECT_PDF" || R1_OK=0
    check R1_REJECT_EXE 400 "$REJECT_EXE" || R1_OK=0
    check R1_REJECT_OVERSIZE 400 "$REJECT_OVERSIZE" || R1_OK=0
    check R1_REJECT_NO_TOKEN 400 "$REJECT_NO_TOKEN" || R1_OK=0

    emit R1_DRAFT_DISABLED "$DRAFT_DISABLED"
    emit R1_ENABLE_VERSION "$ENABLE_VERSION"
    emit R1_ENABLE_DISABLES_PREV "$ENABLE_DISABLES_PREV"
    emit R1_ACTIVE_COUNT "$ACTIVE_COUNT"
    emit R1_REJECT_PDF "$REJECT_PDF"
    emit R1_REJECT_EXE "$REJECT_EXE"
    emit R1_REJECT_OVERSIZE "$REJECT_OVERSIZE"
    emit R1_REJECT_NO_TOKEN "$REJECT_NO_TOKEN"
    emit R1_OK "$R1_OK"
    [ "$R1_OK" = "1" ] || MODE_FAIL=1
    ;;

  r2)
    ARTIFACT="$OUT_DIR/R2-instance-render.txt"
    test_db_env
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3164 R2：实例渲染（跨 run token / 未知 token / sha256 稳定 / 冻结版本）"
    run_go_test "RENDERUNIT" ./services '^TestRenderAgreementDocx|^TestExtractAgreementTokens|^TestAgreementTokenValues|^TestFormatAgreementMoney|^TestAgreementDepositTierLabel' "$WORK/r2unit.log"; URC=$?
    run_go_test "INSTANCE" ./handlers '^TestAgreementInstanceRender3164$' "$WORK/r2.log"; RC=$?
    L="$WORK/r2.log.clean"
    SUBST_ORDER_NO="$(pick R2_SUBST_ORDER_NO "$L")"
    SUBST_CUSTOMER="$(pick R2_SUBST_CUSTOMER "$L")"
    SUBST_GUARANTORS="$(pick R2_SUBST_GUARANTORS "$L")"
    SPLIT_RUN="$(pick R2_SPLIT_RUN_REPLACED "$L")"
    UNKNOWN_KEPT="$(pick R2_UNKNOWN_TOKEN_KEPT "$L")"
    SHA_STABLE="$(pick R2_SHA_STABLE "$L")"
    INSTANCE_PERSISTED="$(pick R2_INSTANCE_PERSISTED "$L")"
    FROZEN="$(pick R2_FROZEN_TEMPLATE "$L")"
    MISSING_TRUTH="$(pick R2_MISSING_TRUTH_ERRORS "$L")"
    [ "$URC" = "0" ] || { info "MISMATCH render unit exit=$URC"; MODE_FAIL=1; }
    [ "$RC" = "0" ] || { info "MISMATCH instance exit=$RC"; MODE_FAIL=1; }

    R2_OK=1
    check R2_SUBST_ORDER_NO 1 "$SUBST_ORDER_NO" || R2_OK=0
    check R2_SUBST_CUSTOMER 1 "$SUBST_CUSTOMER" || R2_OK=0
    check R2_SUBST_GUARANTORS 1 "$SUBST_GUARANTORS" || R2_OK=0
    check R2_SPLIT_RUN_REPLACED 1 "$SPLIT_RUN" || R2_OK=0
    check R2_UNKNOWN_TOKEN_KEPT 1 "$UNKNOWN_KEPT" || R2_OK=0
    check R2_SHA_STABLE 1 "$SHA_STABLE" || R2_OK=0
    check R2_INSTANCE_PERSISTED 1 "$INSTANCE_PERSISTED" || R2_OK=0
    check R2_FROZEN_TEMPLATE 1 "$FROZEN" || R2_OK=0
    check R2_MISSING_TRUTH_ERRORS 1 "$MISSING_TRUTH" || R2_OK=0

    emit R2_SUBST_ORDER_NO "$SUBST_ORDER_NO"
    emit R2_SUBST_CUSTOMER "$SUBST_CUSTOMER"
    emit R2_SUBST_GUARANTORS "$SUBST_GUARANTORS"
    emit R2_SPLIT_RUN_REPLACED "$SPLIT_RUN"
    emit R2_UNKNOWN_TOKEN_KEPT "$UNKNOWN_KEPT"
    emit R2_SHA_STABLE "$SHA_STABLE"
    emit R2_INSTANCE_PERSISTED "$INSTANCE_PERSISTED"
    emit R2_FROZEN_TEMPLATE "$FROZEN"
    emit R2_MISSING_TRUTH_ERRORS "$MISSING_TRUTH"
    emit R2_OK "$R2_OK"
    [ "$R2_OK" = "1" ] || MODE_FAIL=1
    ;;

  r3)
    ARTIFACT="$OUT_DIR/R3-upload-review.txt"
    test_db_env
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3164 R3：上传 → pending_review；重复上传恒 1 行；驳回/通过/再传状态机；越权与坏文件拒绝"
    info "注：ROW_COUNT / UPLOAD_COUNT / LOG_ROWS 三个 token 在「驳回后」检查点采集（此时恰为 1 行 / 2 次上传 / 3 条日志）"
    run_go_test "TEST" ./handlers '^TestAgreementUploadReview3164$' "$WORK/r3.log"; RC=$?
    L="$WORK/r3.log.clean"
    UP_PENDING="$(pick R3_UPLOAD_PENDING_REVIEW "$L")"
    ROW_COUNT="$(pick R3_ROW_COUNT "$L")"
    UPLOAD_COUNT="$(pick R3_UPLOAD_COUNT "$L")"
    LOG_ROWS="$(pick R3_LOG_ROWS "$L")"
    APPROVED="$(pick R3_APPROVE_APPROVED "$L")"
    REASON_SAVED="$(pick R3_REJECT_REASON_SAVED "$L")"
    REPENDING="$(pick R3_REUPLOAD_REPENDING "$L")"
    REJECT_EXE="$(pick R3_REJECT_EXE "$L")"
    REJECT_OVERSIZE="$(pick R3_REJECT_OVERSIZE "$L")"
    OTHER_USER="$(pick R3_OTHER_USER_UPLOAD "$L")"
    CUSTOMER_REVIEW="$(pick R3_CUSTOMER_REVIEW "$L")"
    CROSS_TENANT="$(pick R3_CROSS_TENANT_REVIEW "$L")"
    [ "$RC" = "0" ] || { info "MISMATCH go test exit=$RC"; MODE_FAIL=1; }

    R3_OK=1
    check R3_UPLOAD_PENDING_REVIEW 1 "$UP_PENDING" || R3_OK=0
    check R3_ROW_COUNT 1 "$ROW_COUNT" || R3_OK=0
    check R3_UPLOAD_COUNT 2 "$UPLOAD_COUNT" || R3_OK=0
    check R3_LOG_ROWS 3 "$LOG_ROWS" || R3_OK=0
    check R3_APPROVE_APPROVED 1 "$APPROVED" || R3_OK=0
    check R3_REJECT_REASON_SAVED 1 "$REASON_SAVED" || R3_OK=0
    check R3_REUPLOAD_REPENDING 1 "$REPENDING" || R3_OK=0
    check R3_REJECT_EXE 400 "$REJECT_EXE" || R3_OK=0
    check R3_REJECT_OVERSIZE 400 "$REJECT_OVERSIZE" || R3_OK=0
    check R3_OTHER_USER_UPLOAD 404 "$OTHER_USER" || R3_OK=0
    check R3_CUSTOMER_REVIEW 403 "$CUSTOMER_REVIEW" || R3_OK=0
    check R3_CROSS_TENANT_REVIEW 404 "$CROSS_TENANT" || R3_OK=0

    emit R3_UPLOAD_PENDING_REVIEW "$UP_PENDING"
    emit R3_ROW_COUNT "$ROW_COUNT"
    emit R3_UPLOAD_COUNT "$UPLOAD_COUNT"
    emit R3_LOG_ROWS "$LOG_ROWS"
    emit R3_APPROVE_APPROVED "$APPROVED"
    emit R3_REJECT_REASON_SAVED "$REASON_SAVED"
    emit R3_REUPLOAD_REPENDING "$REPENDING"
    emit R3_REJECT_EXE "$REJECT_EXE"
    emit R3_REJECT_OVERSIZE "$REJECT_OVERSIZE"
    emit R3_OTHER_USER_UPLOAD "$OTHER_USER"
    emit R3_CUSTOMER_REVIEW "$CUSTOMER_REVIEW"
    emit R3_CROSS_TENANT_REVIEW "$CROSS_TENANT"
    emit R3_OK "$R3_OK"
    [ "$R3_OK" = "1" ] || MODE_FAIL=1
    ;;

  r4)
    ARTIFACT="$OUT_DIR/R4-gate.txt"
    test_db_env
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3164 R4：PayOrder / PrepayOrder / UpdateShipping 三入口门禁（403/40330）+ 放行与免拦截对照"
    run_go_test "TEST" ./handlers '^TestAgreementGate3164$' "$WORK/r4.log"; RC=$?
    L="$WORK/r4.log.clean"
    NO_TEMPLATE="$(pick R4_NO_TEMPLATE_PAY "$L")"
    PAY_NOT_UPLOADED="$(pick R4_PAY_NOT_UPLOADED "$L")"
    PREPAY_PENDING="$(pick R4_PREPAY_PENDING "$L")"
    SHIP_REJECTED="$(pick R4_SHIP_REJECTED "$L")"
    APPROVED_PAY="$(pick R4_APPROVED_PAY "$L")"
    APPROVED_SHIP="$(pick R4_APPROVED_SHIP "$L")"
    CANCELLED="$(pick R4_CANCELLED_REQUIRED "$L")"
    REASONS="$(pick R4_GATE_REASONS "$L")"
    DB_FAIL_CLOSED="$(pick R4_DB_ERROR_FAIL_CLOSED "$L")"
    [ "$RC" = "0" ] || { info "MISMATCH go test exit=$RC"; MODE_FAIL=1; }

    R4_OK=1
    check R4_NO_TEMPLATE_PAY 200 "$NO_TEMPLATE" || R4_OK=0
    check R4_PAY_NOT_UPLOADED 40330 "$PAY_NOT_UPLOADED" || R4_OK=0
    check R4_PREPAY_PENDING 40330 "$PREPAY_PENDING" || R4_OK=0
    check R4_SHIP_REJECTED 40330 "$SHIP_REJECTED" || R4_OK=0
    check R4_APPROVED_PAY 200 "$APPROVED_PAY" || R4_OK=0
    check R4_APPROVED_SHIP 200 "$APPROVED_SHIP" || R4_OK=0
    check R4_CANCELLED_REQUIRED 0 "$CANCELLED" || R4_OK=0
    check R4_GATE_REASONS 1 "$REASONS" || R4_OK=0
    check R4_DB_ERROR_FAIL_CLOSED 1 "$DB_FAIL_CLOSED" || R4_OK=0

    emit R4_NO_TEMPLATE_PAY "$NO_TEMPLATE"
    emit R4_PAY_NOT_UPLOADED "$PAY_NOT_UPLOADED"
    emit R4_PREPAY_PENDING "$PREPAY_PENDING"
    emit R4_SHIP_REJECTED "$SHIP_REJECTED"
    emit R4_APPROVED_PAY "$APPROVED_PAY"
    emit R4_APPROVED_SHIP "$APPROVED_SHIP"
    emit R4_CANCELLED_REQUIRED "$CANCELLED"
    emit R4_GATE_REASONS "$REASONS"
    emit R4_DB_ERROR_FAIL_CLOSED "$DB_FAIL_CLOSED"
    emit R4_OK "$R4_OK"
    [ "$R4_OK" = "1" ] || MODE_FAIL=1
    ;;

  r5)
    ARTIFACT="$OUT_DIR/R5-pc-admin.txt"
    node_env >/dev/null
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3164 R5：PC 后台接线（node --test 源码接线断言 + 注入负例）+ eslint + vite build"
    (
      cd "$REPO/frontend-pc" || exit 2
      node --test tests/agreementAdminWiring-3164.test.mjs
    ) > "$WORK/r5-test.log" 2>&1
    TEST_EXIT=$?
    strip_ansi "$WORK/r5-test.log" > "$WORK/r5-test.log.clean"
    grep -E '^# .*R5_|^# (pass|fail) ' "$WORK/r5-test.log.clean" | sed 's/^# /# TEST /' | tee -a "$BODY" | tail -20

    L="$WORK/r5-test.log.clean"
    T_LIST="$(pick R5_TEMPLATE_LIST "$L")"
    T_UPLOAD="$(pick R5_TEMPLATE_UPLOAD "$L")"
    T_ENABLE="$(pick R5_TEMPLATE_ENABLE "$L")"
    T_DISABLE="$(pick R5_TEMPLATE_DISABLE "$L")"
    T_DOWNLOAD="$(pick R5_TEMPLATE_DOWNLOAD "$L")"
    R_QUEUE="$(pick R5_REVIEW_QUEUE "$L")"
    R_ACTIONS="$(pick R5_REVIEW_ACTIONS "$L")"
    R_REASON="$(pick R5_REJECT_REASON_REQUIRED "$L")"
    R_PREVIEW="$(pick R5_REVIEW_PREVIEW "$L")"
    M_OWNER="$(pick R5_MENU_PERM_WIRED "$L")"
    M_ITEMS="$(pick R5_MENU_ITEMS "$L")"
    M_ROUTES="$(pick R5_ROUTES "$L")"
    NAIVE_RED="$(pick R5_NAIVE_RED "$L")"
    SIGNED_VIA_API="$(pick R5_SIGNED_VIA_API "$L")"
    SIGNED_PUBLIC_URL="$(pick R5_SIGNED_PUBLIC_URL "$L" -1)"

    (
      cd "$REPO/frontend-pc" || exit 2
      heavy npx eslint src/pages/admin/agreement/AgreementTemplates.jsx \
        src/pages/admin/agreement/AgreementReview.jsx src/App.jsx src/config/menuPermissions.js \
        tests/agreementAdminWiring-3164.test.mjs
    ) > "$WORK/r5-eslint.log" 2>&1
    ESLINT_RC=$?
    ESLINT_ERRORS="$(grep -oE '[0-9]+ errors?' "$WORK/r5-eslint.log" | tail -n 1 | grep -oE '[0-9]+' || true)"
    [ -n "$ESLINT_ERRORS" ] || ESLINT_ERRORS=0
    if [ "$ESLINT_RC" != "0" ] && [ "$ESLINT_ERRORS" = "0" ]; then ESLINT_ERRORS=1; fi
    info "eslint exit=$ESLINT_RC errors=$ESLINT_ERRORS"

    (
      cd "$REPO/frontend-pc" || exit 2
      heavy npm run build
    ) > "$WORK/r5-build.log" 2>&1
    BUILD_EXIT=$?
    tail -3 "$WORK/r5-build.log" | sed 's/^/# BUILD /' | tee -a "$BODY"

    TEMPLATE_WIRED=0
    if [ "$T_LIST$T_UPLOAD$T_ENABLE$T_DISABLE$T_DOWNLOAD" = "11111" ]; then TEMPLATE_WIRED=1; fi
    REVIEW_WIRED=0
    if [ "$R_QUEUE$R_ACTIONS$R_REASON$R_PREVIEW" = "1111" ]; then REVIEW_WIRED=1; fi
    MENU_WIRED=0
    if [ "$M_OWNER$M_ITEMS$M_ROUTES" = "111" ]; then MENU_WIRED=1; fi

    R5_OK=1
    check R5_TEST_EXIT 0 "$TEST_EXIT" || R5_OK=0
    check R5_TEMPLATE_PAGE_WIRED 1 "$TEMPLATE_WIRED" || R5_OK=0
    check R5_REVIEW_PAGE_WIRED 1 "$REVIEW_WIRED" || R5_OK=0
    check R5_MENU_PERM_WIRED 1 "$MENU_WIRED" || R5_OK=0
    check R5_NAIVE_RED 1 "$NAIVE_RED" || R5_OK=0
    check R5_SIGNED_VIA_API 1 "$SIGNED_VIA_API" || R5_OK=0
    check R5_SIGNED_PUBLIC_URL 0 "$SIGNED_PUBLIC_URL" || R5_OK=0
    check R5_ESLINT_ERRORS 0 "$ESLINT_ERRORS" || R5_OK=0
    check R5_BUILD_EXIT 0 "$BUILD_EXIT" || R5_OK=0

    emit R5_TEST_EXIT "$TEST_EXIT"
    emit R5_TEMPLATE_PAGE_WIRED "$TEMPLATE_WIRED"
    emit R5_REVIEW_PAGE_WIRED "$REVIEW_WIRED"
    emit R5_MENU_PERM_WIRED "$MENU_WIRED"
    emit R5_NAIVE_RED "$NAIVE_RED"
    emit R5_SIGNED_VIA_API "$SIGNED_VIA_API"
    emit R5_SIGNED_PUBLIC_URL "$SIGNED_PUBLIC_URL"
    emit R5_ESLINT_ERRORS "$ESLINT_ERRORS"
    emit R5_BUILD_EXIT "$BUILD_EXIT"
    emit R5_OK "$R5_OK"
    [ "$R5_OK" = "1" ] || MODE_FAIL=1
    ;;

  r6)
    ARTIFACT="$OUT_DIR/R6-mobile.txt"
    node_env >/dev/null
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3164 R6：page-smoke render（订单详情卡片 / 签署页 / 40330 页内对话框）+ weapp 原生标签探针 + weapp 取图来源"
    (
      cd "$REPO/frontend-mobile" || exit 2
      npx vitest run scripts/page-smoke/agreement-3164.test.jsx scripts/page-smoke/agreement-picker-3164.test.jsx
    ) > "$WORK/r6-test.log" 2>&1
    TEST_EXIT=$?
    strip_ansi "$WORK/r6-test.log" > "$WORK/r6-test.log.clean"
    grep -E 'R6_[A-Z_]+=[0-9]+|Tests +[0-9]' "$WORK/r6-test.log.clean" | sed 's/^/# TEST /' | tee -a "$BODY" | tail -20

    (
      cd "$REPO/frontend-mobile" || exit 2
      heavy npm run build:weapp
    ) > "$WORK/r6-weapp.log" 2>&1
    WEAPP_EXIT=$?
    info "build:weapp exit=$WEAPP_EXIT"
    RAW_HTML=0
    if [ "$WEAPP_EXIT" = "0" ]; then
      RAW_HTML="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
      info "weapp 原生 HTML 标签命中文件数=$RAW_HTML"
    else
      # 构建失败不得静默判绿：探针取不可用值并让本行 FAIL。
      RAW_HTML=1
      tail -5 "$WORK/r6-weapp.log" | sed 's/^/# BUILD-FAIL /' | tee -a "$BODY"
    fi

    L="$WORK/r6-test.log.clean"
    CUSTOMER_CARD="$(pick R6_CUSTOMER_CARD "$L")"
    STAFF_CARD="$(pick R6_STAFF_CARD "$L")"
    UPLOAD_ENTRY="$(pick R6_UPLOAD_ENTRY "$L")"
    DIALOG="$(pick R6_40330_DIALOG "$L")"
    WEAPP_CUSTOMER_CARD="$(pick R6_WEAPP_CUSTOMER_CARD "$L")"
    WEAPP_40330_DIALOG="$(pick R6_WEAPP_40330_DIALOG "$L")"
    NAIVE_RED="$(pick R6_NAIVE_RED "$L")"
    PICKER_ALBUM="$(pick R6_WEAPP_PICKER_ALBUM "$L")"
    PICKER_CAMERA="$(pick R6_WEAPP_PICKER_CAMERA "$L")"

    # 移动端 ESLint：只有 error 计数进契约（warning 不阻断，见 AGENTS.md）。
    (
      cd "$REPO/frontend-mobile" || exit 2
      heavy npx eslint "src/**/*.{js,jsx,mjs}"
    ) > "$WORK/r6-eslint.log" 2>&1
    ESLINT_RC=$?
    ESLINT_TOTAL="$(grep -oE '[0-9]+ errors?' "$WORK/r6-eslint.log" | tail -n 1 | grep -oE '[0-9]+' || true)"
    [ -n "$ESLINT_TOTAL" ] || ESLINT_TOTAL=0
    ESLINT_UNDEF="$(grep -cE 'no-undef' "$WORK/r6-eslint.log" || true)"
    [ -n "$ESLINT_UNDEF" ] || ESLINT_UNDEF=0
    ESLINT_ERRORS="$ESLINT_TOTAL"
    if [ "$ESLINT_UNDEF" -gt "$ESLINT_ERRORS" ]; then ESLINT_ERRORS="$ESLINT_UNDEF"; fi
    if [ "$ESLINT_RC" != "0" ] && [ "$ESLINT_ERRORS" = "0" ]; then ESLINT_ERRORS=1; fi
    info "eslint exit=$ESLINT_RC errors=$ESLINT_ERRORS no-undef=$ESLINT_UNDEF"

    R6_OK=1
    check R6_TEST_EXIT 0 "$TEST_EXIT" || R6_OK=0
    check R6_CUSTOMER_CARD 1 "$CUSTOMER_CARD" || R6_OK=0
    check R6_STAFF_CARD 1 "$STAFF_CARD" || R6_OK=0
    check R6_UPLOAD_ENTRY 1 "$UPLOAD_ENTRY" || R6_OK=0
    check R6_40330_DIALOG 1 "$DIALOG" || R6_OK=0
    check R6_WEAPP_CUSTOMER_CARD 1 "$WEAPP_CUSTOMER_CARD" || R6_OK=0
    check R6_WEAPP_40330_DIALOG 1 "$WEAPP_40330_DIALOG" || R6_OK=0
    check R6_NAIVE_RED 1 "$NAIVE_RED" || R6_OK=0
    check R6_WEAPP_RAW_HTML 0 "$RAW_HTML" || R6_OK=0
    check R6_WEAPP_PICKER_ALBUM 1 "$PICKER_ALBUM" || R6_OK=0
    check R6_WEAPP_PICKER_CAMERA 1 "$PICKER_CAMERA" || R6_OK=0
    check R6_ESLINT_ERRORS 0 "$ESLINT_ERRORS" || R6_OK=0

    emit R6_TEST_EXIT "$TEST_EXIT"
    emit R6_CUSTOMER_CARD "$CUSTOMER_CARD"
    emit R6_STAFF_CARD "$STAFF_CARD"
    emit R6_UPLOAD_ENTRY "$UPLOAD_ENTRY"
    emit R6_40330_DIALOG "$DIALOG"
    emit R6_WEAPP_CUSTOMER_CARD "$WEAPP_CUSTOMER_CARD"
    emit R6_WEAPP_40330_DIALOG "$WEAPP_40330_DIALOG"
    emit R6_NAIVE_RED "$NAIVE_RED"
    emit R6_WEAPP_RAW_HTML "$RAW_HTML"
    emit R6_WEAPP_PICKER_ALBUM "$PICKER_ALBUM"
    emit R6_WEAPP_PICKER_CAMERA "$PICKER_CAMERA"
    emit R6_ESLINT_ERRORS "$ESLINT_ERRORS"
    emit R6_OK "$R6_OK"
    [ "$R6_OK" = "1" ] || MODE_FAIL=1
    ;;

  r7)
    ARTIFACT="$OUT_DIR/R7-docs.txt"
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3164 R7：端点登记（11 条）+ 四份核心文档断言"

    bash "$REPO/scripts/api-endpoint-check.sh" --check "$OUT_DIR/api-endpoints.txt" > "$WORK/r7-api.log" 2>&1
    API_RC=$?
    tail -2 "$WORK/r7-api.log" | sed 's/^/# API /' | tee -a "$BODY"
    API_UNKNOWN="$(grep -oE 'UNKNOWN=[0-9]+' "$WORK/r7-api.log" | tail -n 1 | cut -d= -f2)"
    API_TOTAL="$(grep -oE 'TOTAL=[0-9]+' "$WORK/r7-api.log" | tail -n 1 | cut -d= -f2)"
    [ -n "$API_UNKNOWN" ] || API_UNKNOWN=-1
    [ -n "$API_TOTAL" ] || API_TOTAL=-1

    has_all() { # <file> <needle...>
      local file="$1"; shift
      local needle
      for needle in "$@"; do
        grep -Fq -- "$needle" "$file" || { info "MISSING $file :: $needle"; return 1; }
      done
      return 0
    }

    UI_ENTRY=0
    UI_STATES=0
    UI_GATE=0
    if has_all "$REPO/docs/spec/ui/ui.md" "担保协议卡片（#3164" "下载协议" "上传签字件" "/agreement-sign?order_id="; then UI_ENTRY=1; fi
    if has_all "$REPO/docs/spec/ui/ui.md" "not_uploaded" "pending_review" "approved" "rejected"; then UI_STATES=1; fi
    if has_all "$REPO/docs/spec/ui/ui.md" "40330" "页内对话框" "禁止全局跳转"; then UI_GATE=1; fi

    FEATURES_MATERIAL=0
    if has_all "$REPO/docs/spec/features.md" "差额档材料清单（担保协议，#3164）" "协议模板" "扫描件" "未 approved" "禁止支付、禁止发货"; then FEATURES_MATERIAL=1; fi

    CASES_STEPS=0
    if has_all "$REPO/docs/cases/lease.md" "差额档担保协议（#3164）" "下载协议" "上传签字件" "pending_review" "approved"; then CASES_STEPS=1; fi

    API_DOC=0
    if has_all "$REPO/docs/spec/api/api.md" "### 6.18 担保协议（#3164）" "40330" "GET /api/orders/:id/agreement/instance" "POST /api/orders/:id/agreement/review"; then API_DOC=1; fi
    info "api.md 端点章节登记=$API_DOC"

    R7_OK=1
    check R7_API_UNKNOWN 0 "$API_UNKNOWN" || R7_OK=0
    check R7_API_TOTAL 11 "$API_TOTAL" || R7_OK=0
    check R7_UI_ENTRY 1 "$UI_ENTRY" || R7_OK=0
    check R7_UI_STATES 1 "$UI_STATES" || R7_OK=0
    check R7_UI_GATE_COPY 1 "$UI_GATE" || R7_OK=0
    check R7_FEATURES_MATERIAL 1 "$FEATURES_MATERIAL" || R7_OK=0
    check R7_CASES_STEPS 1 "$CASES_STEPS" || R7_OK=0
    [ "$API_RC" = "0" ] || { info "MISMATCH api-endpoint-check exit=$API_RC"; R7_OK=0; }
    [ "$API_DOC" = "1" ] || R7_OK=0

    emit R7_API_UNKNOWN "$API_UNKNOWN"
    emit R7_API_TOTAL "$API_TOTAL"
    emit R7_UI_ENTRY "$UI_ENTRY"
    emit R7_UI_STATES "$UI_STATES"
    emit R7_UI_GATE_COPY "$UI_GATE"
    emit R7_FEATURES_MATERIAL "$FEATURES_MATERIAL"
    emit R7_CASES_STEPS "$CASES_STEPS"
    emit R7_OK "$R7_OK"
    [ "$R7_OK" = "1" ] || MODE_FAIL=1
    ;;

  r9)
    ARTIFACT="$OUT_DIR/R9-signed-download.txt"
    test_db_env
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3164 R9：签署件鉴权下载（第 11 个端点）——承租人 200 / 他人 404 / 他租户员工 404 / 匿名 401 / 无件 404；载荷无公开直链"
    run_go_test "TEST" ./handlers '^TestAgreementSignedDownload3164$' "$WORK/r9.log"; RC=$?
    L="$WORK/r9.log.clean"
    OWNER="$(pick R9_SIGNED_OWNER "$L")"
    OTHER_USER="$(pick R9_SIGNED_OTHER_USER "$L")"
    CROSS_TENANT="$(pick R9_SIGNED_CROSS_TENANT_STAFF "$L")"
    ANON="$(pick R9_SIGNED_ANON "$L")"
    EMPTY="$(pick R9_SIGNED_EMPTY "$L")"
    CONTENT_TYPE="$(pick R9_SIGNED_CONTENT_TYPE "$L")"
    NO_PUBLIC_URL="$(pick R9_PAYLOAD_NO_PUBLIC_URL "$L")"
    [ "$RC" = "0" ] || { info "MISMATCH go test exit=$RC"; MODE_FAIL=1; }

    R9_OK=1
    check R9_SIGNED_OWNER 200 "$OWNER" || R9_OK=0
    check R9_SIGNED_OTHER_USER 404 "$OTHER_USER" || R9_OK=0
    check R9_SIGNED_CROSS_TENANT_STAFF 404 "$CROSS_TENANT" || R9_OK=0
    check R9_SIGNED_ANON 401 "$ANON" || R9_OK=0
    check R9_SIGNED_EMPTY 404 "$EMPTY" || R9_OK=0
    check R9_SIGNED_CONTENT_TYPE 1 "$CONTENT_TYPE" || R9_OK=0
    check R9_PAYLOAD_NO_PUBLIC_URL 1 "$NO_PUBLIC_URL" || R9_OK=0

    emit R9_SIGNED_OWNER "$OWNER"
    emit R9_SIGNED_OTHER_USER "$OTHER_USER"
    emit R9_SIGNED_CROSS_TENANT_STAFF "$CROSS_TENANT"
    emit R9_SIGNED_ANON "$ANON"
    emit R9_SIGNED_EMPTY "$EMPTY"
    emit R9_SIGNED_CONTENT_TYPE "$CONTENT_TYPE"
    emit R9_PAYLOAD_NO_PUBLIC_URL "$NO_PUBLIC_URL"
    emit R9_OK "$R9_OK"
    [ "$R9_OK" = "1" ] || MODE_FAIL=1
    ;;
esac

# 写 artifact：首行 provenance → 内容 → RESULT（verify_lib_finish 对账后追加）。
{
  cat "$PROVENANCE"
  cat "$BODY"
} > "$ARTIFACT.tmp"

# verify_lib_finish 需要 artifact 已落盘才能对账本行 token；先写临时内容，
# 再按对账结果追加 RESULT 行（FAIL 时必须显式写 FAIL，不静默判绿）。
mv "$ARTIFACT.tmp" "$ARTIFACT"
FINISH_OUT="$WORK/finish.txt"
verify_lib_finish "$ISSUE" --dir "$OUT_DIR" > "$FINISH_OUT" 2>&1
FINISH_RC=$?
cat "$FINISH_OUT" | sed 's/^/# FINISH /' | tail -5
RESULT_LINE="$(grep -E '^RESULT: (PASS|FAIL)$' "$FINISH_OUT" | tail -n 1)"
if [ -z "$RESULT_LINE" ]; then
  # 对账脚本异常（如 rc=2）不得静默：显式 FAIL。
  RESULT_LINE="RESULT: FAIL"
fi
if [ "$MODE_FAIL" != "0" ] && [ "$RESULT_LINE" = "RESULT: PASS" ]; then
  RESULT_LINE="RESULT: FAIL"
fi
printf '%s\n' "$RESULT_LINE" >> "$ARTIFACT"
tail -1 "$ARTIFACT"
[ "$RESULT_LINE" = "RESULT: PASS" ] && [ "$FINISH_RC" = "0" ] && exit 0
exit 1
