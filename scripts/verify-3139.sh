#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3139.sh — evidence runner for #3139
#   网点 / 中转网点成员创建：全部失败仍 2xx + 跨租户闸门误判商户锚用户（#3136 同类）
#
# 用法：bash scripts/verify-3139.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3139/R1-site-allfail-redgreen.txt
#       同一用例（TestSiteAddMemberAllFail3139）在**修前 handler**
#       （`-overlay` 换回 BASE_REF 的 site_member.go）与**修后 handler** 各跑一次：
#       修前 201/20100 + data.bind_errors + 0 行，修后 502/50000 + 中文 + 无 bind_errors + 0 行；
#       同次绿样跑「部分成功」子用例 → 201/20100 + directly_added=1 + bind_errors=1 + 1 行。
#       → RED_ALLFAIL_SITE_STATUS / RED_ALLFAIL_SITE_CODE / RED_ALLFAIL_SITE_BIND_ERRORS
#         / RED_ALLFAIL_SITE_MEMBERS / GREEN_ALLFAIL_SITE_STATUS / GREEN_ALLFAIL_SITE_CODE
#         / GREEN_ALLFAIL_SITE_MSG_CJK / GREEN_ALLFAIL_SITE_BIND_ERRORS_FIELD
#         / GREEN_ALLFAIL_SITE_MEMBERS / R1_OK
#   r2  docs/evidence/3139/R2-transit-allfail-partial.txt
#       中转入口（overlay transit_site_admin.go）修前 200/20000 + data.bind_errors，
#       修后 502/50000 + 中文 + 无 data 字段；网点「部分成功」契约保持。
#       → RED_ALLFAIL_TRANSIT_STATUS / RED_ALLFAIL_TRANSIT_CODE / RED_ALLFAIL_TRANSIT_BIND_ERRORS
#         / GREEN_ALLFAIL_TRANSIT_STATUS / GREEN_ALLFAIL_TRANSIT_CODE / GREEN_ALLFAIL_TRANSIT_MSG_CJK
#         / GREEN_ALLFAIL_TRANSIT_DATA_FIELD / PARTIAL_SITE_STATUS / PARTIAL_SITE_DIRECT
#         / PARTIAL_SITE_BIND_ERRORS / PARTIAL_SITE_MEMBERS / R2_OK
#   r3  docs/evidence/3139/R3-scope-anchors.txt
#       锚点集合五例（平台租户锚 / 存量平台网点 / 跨商户 / 零锚 / 商户解析歧义）
#       + 修前红样（overlay site_member.go，同一 fixture 得 409/40911）。
#       → PLATFORM_USER_* / LEGACY_SITE_* / CROSS_MERCHANT_* / EMPTY_TENANT_*
#         / AMBIGUOUS_TENANT_STATUS / RED_PLATFORM_USER_* / R3_OK
#   r4  docs/evidence/3139/R4-build-neighbors-parity.txt
#       `go build ./...` + 编译冒烟 + 邻居 6 例 + 三端点失败文案一致性闸。
#       → BUILD_EXIT / COMPILE_SMOKE_EXIT / NEIGHBOR_TOTAL / NEIGHBOR_PASS
#         / PARITY_ALLFAIL_MSG_FILES / R4_OK
#
# 修前基点：BASE_REF = 本单**最早** `fix(issue-3139)` 提交的父提交（不存在时取 HEAD）；
#   FIX_REF = 最新 `fix(issue-3139)` 提交（provenance 归属）。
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

ISSUE=3139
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
FIX_COMMIT_PIN="d05586b68dca9a22588ff22c8c8313796d45be8c"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

if [ -z "${BASE_REF:-}" ]; then
  FIX_FIRST_PIN="d05586b68dca9a22588ff22c8c8313796d45be8c"
  FIRST_FIX="${FIRST_FIX:-$FIX_FIRST_PIN}"
  if [ -n "${FIRST_FIX:-}" ] && git rev-parse --verify "${FIRST_FIX}^" >/dev/null 2>&1; then
    BASE_REF="$(git rev-parse "${FIRST_FIX}^")"
  else
    BASE_REF="$FIX_REF"
  fi
fi
export BASE_REF

# 一次性测试库（与 #3136/#3126 同口径的 15433 实例），绝不连开发库。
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
# 改动（与 #3136 同口径），否则 P4 在 gate 内重跑上一个模式会把下一个模式判成 dirty。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3139 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3139 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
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
    ARTIFACT="$OUT_DIR/R1-site-allfail-redgreen.txt"
    test_db_env
    info "BASE_REF=$BASE_REF FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3139 SD1：网点入口全部失败不得 2xx（红→绿），部分成功契约保持"

    # --- 修前红样：只把 site_member.go 换回 BASE_REF（测试文件保持工作树版本）。
    RED_RC=0
    if overlay_product "backend/handlers/site_member.go" \
        "$WORK/pre/handlers/site_member.go" "$WORK/overlay-site.json"; then
      run_go_test "PRETEST" '^TestSiteAddMemberAllFail3139$' "$WORK/red.log" \
        -overlay "$WORK/overlay-site.json" || RED_RC=$?
    else
      MODE_FAIL=1
    fi
    RED_STATUS="$(pick ALLFAIL_SITE_STATUS "$WORK/red.log.clean")"
    RED_CODE="$(pick ALLFAIL_SITE_CODE "$WORK/red.log.clean")"
    # 红样里旧 handler 会下发 data.bind_errors → 字段存在 = 1（合同名去 _FIELD）。
    RED_BIND="$(pick ALLFAIL_SITE_BIND_ERRORS_FIELD "$WORK/red.log.clean")"
    RED_MEMBERS="$(pick ALLFAIL_SITE_MEMBERS "$WORK/red.log.clean")"
    info "RED run exit=$RED_RC（红样允许非 0：require 必然失败）"

    # --- 修后绿样（同一用例，同一夹具）。
    run_go_test "GREENTEST" '^TestSiteAddMemberAllFail3139$' "$WORK/green.log"; GREEN_RC=$?
    GREEN_STATUS="$(pick ALLFAIL_SITE_STATUS "$WORK/green.log.clean")"
    GREEN_CODE="$(pick ALLFAIL_SITE_CODE "$WORK/green.log.clean")"
    GREEN_CJK="$(pick ALLFAIL_SITE_MSG_CJK "$WORK/green.log.clean")"
    GREEN_BIND="$(pick ALLFAIL_SITE_BIND_ERRORS_FIELD "$WORK/green.log.clean")"
    GREEN_MEMBERS="$(pick ALLFAIL_SITE_MEMBERS "$WORK/green.log.clean")"

    R1_OK=1
    check RED_ALLFAIL_SITE_STATUS 201 "$RED_STATUS" || R1_OK=0
    check RED_ALLFAIL_SITE_CODE 20100 "$RED_CODE" || R1_OK=0
    check RED_ALLFAIL_SITE_BIND_ERRORS 1 "$RED_BIND" || R1_OK=0
    check RED_ALLFAIL_SITE_MEMBERS 0 "$RED_MEMBERS" || R1_OK=0
    check GREEN_ALLFAIL_SITE_STATUS 502 "$GREEN_STATUS" || R1_OK=0
    check GREEN_ALLFAIL_SITE_CODE 50000 "$GREEN_CODE" || R1_OK=0
    check GREEN_ALLFAIL_SITE_MSG_CJK 1 "$GREEN_CJK" || R1_OK=0
    check GREEN_ALLFAIL_SITE_BIND_ERRORS_FIELD 0 "$GREEN_BIND" || R1_OK=0
    check GREEN_ALLFAIL_SITE_MEMBERS 0 "$GREEN_MEMBERS" || R1_OK=0
    [ "$GREEN_RC" = "0" ] || { info "MISMATCH green run exit=$GREEN_RC"; R1_OK=0; }

    emit RED_ALLFAIL_SITE_STATUS "$RED_STATUS"
    emit RED_ALLFAIL_SITE_CODE "$RED_CODE"
    emit RED_ALLFAIL_SITE_BIND_ERRORS "$RED_BIND"
    emit RED_ALLFAIL_SITE_MEMBERS "$RED_MEMBERS"
    emit GREEN_ALLFAIL_SITE_STATUS "$GREEN_STATUS"
    emit GREEN_ALLFAIL_SITE_CODE "$GREEN_CODE"
    emit GREEN_ALLFAIL_SITE_MSG_CJK "$GREEN_CJK"
    emit GREEN_ALLFAIL_SITE_BIND_ERRORS_FIELD "$GREEN_BIND"
    emit GREEN_ALLFAIL_SITE_MEMBERS "$GREEN_MEMBERS"
    emit R1_OK "$R1_OK"
    [ "$R1_OK" = "1" ] || MODE_FAIL=1
    ;;

  r2)
    ARTIFACT="$OUT_DIR/R2-transit-allfail-partial.txt"
    test_db_env
    info "BASE_REF=$BASE_REF FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3139 SD2：中转入口全部失败不得 2xx（红→绿），网点部分成功契约保持"

    # --- 修前红样：只把 transit_site_admin.go 换回 BASE_REF。
    RED_RC=0
    if overlay_product "backend/handlers/transit_site_admin.go" \
        "$WORK/pre/handlers/transit_site_admin.go" "$WORK/overlay-transit.json"; then
      run_go_test "PRETEST" '^TestTransitAddMemberAllFail3139$' "$WORK/red.log" \
        -overlay "$WORK/overlay-transit.json" || RED_RC=$?
    else
      MODE_FAIL=1
    fi
    RED_STATUS="$(pick ALLFAIL_TRANSIT_STATUS "$WORK/red.log.clean")"
    RED_CODE="$(pick ALLFAIL_TRANSIT_CODE "$WORK/red.log.clean")"
    RED_DATA="$(pick ALLFAIL_TRANSIT_DATA_FIELD "$WORK/red.log.clean")"
    info "RED run exit=$RED_RC（红样允许非 0：require 必然失败）"

    # --- 修后绿样：中转全失败 + 网点部分成功。
    run_go_test "GREENTEST" '^TestTransitAddMemberAllFail3139$' "$WORK/green-transit.log"; GREEN_RC=$?
    GREEN_STATUS="$(pick ALLFAIL_TRANSIT_STATUS "$WORK/green-transit.log.clean")"
    GREEN_CODE="$(pick ALLFAIL_TRANSIT_CODE "$WORK/green-transit.log.clean")"
    GREEN_CJK="$(pick ALLFAIL_TRANSIT_MSG_CJK "$WORK/green-transit.log.clean")"
    GREEN_DATA="$(pick ALLFAIL_TRANSIT_DATA_FIELD "$WORK/green-transit.log.clean")"
    run_go_test "PARTIALTEST" '^TestSiteAddMemberAllFail3139$' "$WORK/green-partial.log"; PARTIAL_RC=$?
    PARTIAL_STATUS="$(pick PARTIAL_SITE_STATUS "$WORK/green-partial.log.clean")"
    PARTIAL_DIRECT="$(pick PARTIAL_SITE_DIRECT "$WORK/green-partial.log.clean")"
    PARTIAL_BIND="$(pick PARTIAL_SITE_BIND_ERRORS "$WORK/green-partial.log.clean")"
    PARTIAL_MEMBERS="$(pick PARTIAL_SITE_MEMBERS "$WORK/green-partial.log.clean")"

    R2_OK=1
    check RED_ALLFAIL_TRANSIT_STATUS 200 "$RED_STATUS" || R2_OK=0
    check RED_ALLFAIL_TRANSIT_CODE 20000 "$RED_CODE" || R2_OK=0
    check RED_ALLFAIL_TRANSIT_BIND_ERRORS 1 "$RED_DATA" || R2_OK=0
    check GREEN_ALLFAIL_TRANSIT_STATUS 502 "$GREEN_STATUS" || R2_OK=0
    check GREEN_ALLFAIL_TRANSIT_CODE 50000 "$GREEN_CODE" || R2_OK=0
    check GREEN_ALLFAIL_TRANSIT_MSG_CJK 1 "$GREEN_CJK" || R2_OK=0
    check GREEN_ALLFAIL_TRANSIT_DATA_FIELD 0 "$GREEN_DATA" || R2_OK=0
    check PARTIAL_SITE_STATUS 201 "$PARTIAL_STATUS" || R2_OK=0
    check PARTIAL_SITE_DIRECT 1 "$PARTIAL_DIRECT" || R2_OK=0
    check PARTIAL_SITE_BIND_ERRORS 1 "$PARTIAL_BIND" || R2_OK=0
    check PARTIAL_SITE_MEMBERS 1 "$PARTIAL_MEMBERS" || R2_OK=0
    [ "$GREEN_RC" = "0" ] || { info "MISMATCH green run exit=$GREEN_RC"; R2_OK=0; }
    [ "$PARTIAL_RC" = "0" ] || { info "MISMATCH partial run exit=$PARTIAL_RC"; R2_OK=0; }

    emit RED_ALLFAIL_TRANSIT_STATUS "$RED_STATUS"
    emit RED_ALLFAIL_TRANSIT_CODE "$RED_CODE"
    # 红样里 data.bind_errors 字段存在 = 1（合同 token 名与绿样 _FIELD 区分）。
    emit RED_ALLFAIL_TRANSIT_BIND_ERRORS "$RED_DATA"
    emit GREEN_ALLFAIL_TRANSIT_STATUS "$GREEN_STATUS"
    emit GREEN_ALLFAIL_TRANSIT_CODE "$GREEN_CODE"
    emit GREEN_ALLFAIL_TRANSIT_MSG_CJK "$GREEN_CJK"
    emit GREEN_ALLFAIL_TRANSIT_DATA_FIELD "$GREEN_DATA"
    emit PARTIAL_SITE_STATUS "$PARTIAL_STATUS"
    emit PARTIAL_SITE_DIRECT "$PARTIAL_DIRECT"
    emit PARTIAL_SITE_BIND_ERRORS "$PARTIAL_BIND"
    emit PARTIAL_SITE_MEMBERS "$PARTIAL_MEMBERS"
    emit R2_OK "$R2_OK"
    [ "$R2_OK" = "1" ] || MODE_FAIL=1
    ;;

  r3)
    ARTIFACT="$OUT_DIR/R3-scope-anchors.txt"
    test_db_env
    info "BASE_REF=$BASE_REF FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3139 SD3：网点跨租户闸门改锚点集合（五例 + 修前红样）"

    run_go_test "GREENTEST" '^TestSiteAddMemberScope3139$' "$WORK/green.log"; GREEN_RC=$?
    PLATFORM_STATUS="$(pick PLATFORM_USER_STATUS "$WORK/green.log.clean")"
    PLATFORM_CODE="$(pick PLATFORM_USER_CODE "$WORK/green.log.clean")"
    PLATFORM_MEMBERS="$(pick PLATFORM_USER_MEMBERS "$WORK/green.log.clean")"
    LEGACY_STATUS="$(pick LEGACY_SITE_STATUS "$WORK/green.log.clean")"
    LEGACY_CODE="$(pick LEGACY_SITE_CODE "$WORK/green.log.clean")"
    LEGACY_MEMBERS="$(pick LEGACY_SITE_MEMBERS "$WORK/green.log.clean")"
    CROSS_STATUS="$(pick CROSS_MERCHANT_STATUS "$WORK/green.log.clean")"
    CROSS_CODE="$(pick CROSS_MERCHANT_CODE "$WORK/green.log.clean")"
    CROSS_INVITE="$(pick CROSS_MERCHANT_NEED_INVITE "$WORK/green.log.clean")"
    CROSS_MEMBERS="$(pick CROSS_MERCHANT_MEMBERS "$WORK/green.log.clean")"
    CROSS_BINDS="$(pick CROSS_MERCHANT_IAM_BINDS "$WORK/green.log.clean")"
    EMPTY_STATUS="$(pick EMPTY_TENANT_STATUS "$WORK/green.log.clean")"
    EMPTY_CODE="$(pick EMPTY_TENANT_CODE "$WORK/green.log.clean")"
    AMBIG_STATUS="$(pick AMBIGUOUS_TENANT_STATUS "$WORK/green.log.clean")"

    # --- 修前红样：同一 fixture（平台租户锚用户 + 商户 org 网点）在旧 handler 上 409/40911。
    RED_RC=0
    if overlay_product "backend/handlers/site_member.go" \
        "$WORK/pre/handlers/site_member.go" "$WORK/overlay-site.json"; then
      run_go_test "PRETEST" '^TestSiteAddMemberScope3139$/^platform_tenant_user$' "$WORK/red.log" \
        -overlay "$WORK/overlay-site.json" || RED_RC=$?
    else
      MODE_FAIL=1
    fi
    RED_STATUS="$(pick PLATFORM_USER_STATUS "$WORK/red.log.clean")"
    RED_CODE="$(pick PLATFORM_USER_CODE "$WORK/red.log.clean")"
    info "RED run exit=$RED_RC（红样允许非 0：require 必然失败）"

    R3_OK=1
    check PLATFORM_USER_STATUS 201 "$PLATFORM_STATUS" || R3_OK=0
    check PLATFORM_USER_CODE 20100 "$PLATFORM_CODE" || R3_OK=0
    check PLATFORM_USER_MEMBERS 1 "$PLATFORM_MEMBERS" || R3_OK=0
    check LEGACY_SITE_STATUS 201 "$LEGACY_STATUS" || R3_OK=0
    check LEGACY_SITE_CODE 20100 "$LEGACY_CODE" || R3_OK=0
    check LEGACY_SITE_MEMBERS 1 "$LEGACY_MEMBERS" || R3_OK=0
    check CROSS_MERCHANT_STATUS 409 "$CROSS_STATUS" || R3_OK=0
    check CROSS_MERCHANT_CODE 40911 "$CROSS_CODE" || R3_OK=0
    check CROSS_MERCHANT_NEED_INVITE 1 "$CROSS_INVITE" || R3_OK=0
    check CROSS_MERCHANT_MEMBERS 0 "$CROSS_MEMBERS" || R3_OK=0
    check CROSS_MERCHANT_IAM_BINDS 0 "$CROSS_BINDS" || R3_OK=0
    check EMPTY_TENANT_STATUS 409 "$EMPTY_STATUS" || R3_OK=0
    check EMPTY_TENANT_CODE 40911 "$EMPTY_CODE" || R3_OK=0
    check AMBIGUOUS_TENANT_STATUS 409 "$AMBIG_STATUS" || R3_OK=0
    check RED_PLATFORM_USER_STATUS 409 "$RED_STATUS" || R3_OK=0
    check RED_PLATFORM_USER_CODE 40911 "$RED_CODE" || R3_OK=0
    [ "$GREEN_RC" = "0" ] || { info "MISMATCH green run exit=$GREEN_RC"; R3_OK=0; }

    emit PLATFORM_USER_STATUS "$PLATFORM_STATUS"
    emit PLATFORM_USER_CODE "$PLATFORM_CODE"
    emit PLATFORM_USER_MEMBERS "$PLATFORM_MEMBERS"
    emit LEGACY_SITE_STATUS "$LEGACY_STATUS"
    emit LEGACY_SITE_CODE "$LEGACY_CODE"
    emit LEGACY_SITE_MEMBERS "$LEGACY_MEMBERS"
    emit CROSS_MERCHANT_STATUS "$CROSS_STATUS"
    emit CROSS_MERCHANT_CODE "$CROSS_CODE"
    emit CROSS_MERCHANT_NEED_INVITE "$CROSS_INVITE"
    emit CROSS_MERCHANT_MEMBERS "$CROSS_MEMBERS"
    emit CROSS_MERCHANT_IAM_BINDS "$CROSS_BINDS"
    emit EMPTY_TENANT_STATUS "$EMPTY_STATUS"
    emit EMPTY_TENANT_CODE "$EMPTY_CODE"
    emit AMBIGUOUS_TENANT_STATUS "$AMBIG_STATUS"
    emit RED_PLATFORM_USER_STATUS "$RED_STATUS"
    emit RED_PLATFORM_USER_CODE "$RED_CODE"
    emit R3_OK "$R3_OK"
    [ "$R3_OK" = "1" ] || MODE_FAIL=1
    ;;

  r4)
    ARTIFACT="$OUT_DIR/R4-build-neighbors-parity.txt"
    test_db_env
    info "FIX_REF=$(git rev-parse "$FIX_REF")"
    info "#3139 R4：编译 + 邻居回归 + 三端点全失败文案一致性"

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
      TestSiteAddMemberCrossTenantBlocked_2428
      TestP1Gate2114_MemberViaMerchantRoot_DirectAdd
      TestP1Gate2114_UnrelatedOrg_NeedsApply
      TestSiteMember2934_AddMemberGates
      TestTransitMemberScope2552_RepeatedAddKeepsSingleRow
      TestTransitMemberScope2552_NewUserTenantIsLocal
    )
    NEIGHBOR_TOTAL="${#NEIGHBOR_NAMES[@]}"
    NEIGHBOR_RE="^($(IFS='|'; printf '%s' "${NEIGHBOR_NAMES[*]}"))$"
    run_go_test "NEIGHBOR" "$NEIGHBOR_RE" "$WORK/neighbor.log"; NEIGHBOR_RC=$?
    NEIGHBOR_PASS="$(grep -oE '^(--- PASS: |    --- PASS: )[A-Za-z0-9_]+' "$WORK/neighbor.log.clean" 2>/dev/null \
      | sed -E 's/.*--- PASS: //' | sort -u | grep -c . || true)"
    NEIGHBOR_PASS="${NEIGHBOR_PASS:-0}"
    info "NEIGHBOR run exit=$NEIGHBOR_RC"

    # 三端点文案一致性闸：以 merchant_member.go（#3136 引入）的字面量为准。
    MSG_LITERAL="$(grep -oE '"添加成员失败：[^"]*"' backend/handlers/merchant_member.go 2>/dev/null | head -1)"
    PARITY_FILES=0
    if [ -n "$MSG_LITERAL" ]; then
      for f in backend/handlers/merchant_member.go backend/handlers/site_member.go backend/handlers/transit_site_admin.go; do
        if grep -Fq -- "$MSG_LITERAL" "$f" 2>/dev/null; then
          PARITY_FILES=$((PARITY_FILES + 1))
        fi
      done
    fi
    info "PARITY literal=${MSG_LITERAL:-<missing>}"

    R4_OK=1
    check BUILD_EXIT 0 "$BUILD_EXIT" || R4_OK=0
    check COMPILE_SMOKE_EXIT 0 "$COMPILE_SMOKE_EXIT" || R4_OK=0
    check NEIGHBOR_TOTAL 6 "$NEIGHBOR_TOTAL" || R4_OK=0
    check NEIGHBOR_PASS 6 "$NEIGHBOR_PASS" || R4_OK=0
    check PARITY_ALLFAIL_MSG_FILES 3 "$PARITY_FILES" || R4_OK=0
    [ "$NEIGHBOR_RC" = "0" ] || { info "MISMATCH neighbor run exit=$NEIGHBOR_RC"; R4_OK=0; }

    emit BUILD_EXIT "$BUILD_EXIT"
    emit COMPILE_SMOKE_EXIT "$COMPILE_SMOKE_EXIT"
    emit NEIGHBOR_TOTAL "$NEIGHBOR_TOTAL"
    emit NEIGHBOR_PASS "$NEIGHBOR_PASS"
    emit PARITY_ALLFAIL_MSG_FILES "$PARITY_FILES"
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
