#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3149.sh — evidence runner for #3149
#   `MerchantMemberHandler.AddMember` 的 `userResult.Conflict` 分支本地缓存恢复写
#   被 JWT tenant 过滤吞掉（#3136 同类路径未收口）
#
# 用法：bash scripts/verify-3149.sh <r1|r2|r3>
#   r1  docs/evidence/3149/R1-conflict-cache-restore.txt
#       同一用例（TestMerchantAddMemberConflictCacheRestore3149）在**修前 handler**
#       （`-overlay` 换回 PRE_REF 的 merchant_member.go）与**修后 handler** 各跑一次：
#       修前 201/20100 但 5 个缓存字段全不变（0 行命中，静默）；修后 201/20100 +
#       members=1 + status/deleted_at/name/email/phone 全部刷新。
#       → RED_ADD_STATUS / RED_USER_STATUS_ACTIVE / RED_USER_DELETED_NULL
#         / RED_USER_NAME_OK / RED_USER_EMAIL_OK / RED_USER_PHONE_OK
#         / GREEN_ADD_STATUS / GREEN_ADD_CODE / GREEN_MEMBERS
#         / GREEN_USER_STATUS_ACTIVE / GREEN_USER_DELETED_NULL / GREEN_USER_NAME_OK
#         / GREEN_USER_EMAIL_OK / GREEN_USER_PHONE_OK / R1_OK   （15 token）
#   r2  docs/evidence/3149/R2-no-bleed.txt
#       TestMerchantAddMemberConflictNoBleed3149：刷新只动目标行 —— 诱饵行（同 tenant
#       另一 org）不被写、不重复建本地行、不二次创建 IAM 账号、写锚不变。
#       → ADD_STATUS / MEMBERS / USER_ROWS / IAM_CREATE_CALLS / DECOY_NAME_UNCHANGED
#         / DECOY_STATUS_UNCHANGED / ANCHOR_UNCHANGED / R2_OK   （8 token）
#   r3  docs/evidence/3149/R3-build-neighbors.txt
#       `go build ./...` + 编译冒烟 + 邻居 6 例（#3136 四例 + #2274/#2428 各一例）
#       + 结构闸（恢复谓词不得再含 `existingLocal.ID, tenantID`）。
#       → BUILD_EXIT / COMPILE_SMOKE_EXIT / NEIGHBOR_TOTAL / NEIGHBOR_PASS
#         / RESTORE_TENANT_FILTERS / R3_OK   （6 token）
#
# 修前基点：PRE_REF = 本单**最早** `fix(issue-3149)` 提交的父提交（R1 红样的原始实现；
#   后续轮次的修复提交不得改变这个红样基点）。FIX_REF = 最新 `fix(issue-3149)` 提交
#   （provenance 归属）。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact（其余行未落盘时对账必然 FAIL，属预期）。
#   * 重命令（build / 定向测试）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量套件（P20）：只跑 `-run` 定向用例 + `-run '^$'` 编译冒烟；artifact 里
#     只保留 `--- PASS/FAIL` 与 `ok` 摘要行。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），脚本不写死主机名；数据库不可达时
#   定向测试直接非 0（禁 skip），不静默判绿。
#
# 产物生成顺序：`verify_lib_finish` 对账**全部**合同行，兄弟产物未落盘时本行末行
#   必然 `RESULT: FAIL`（预期）。推荐顺序 r1 → r2 → r3，然后再跑一遍（幂等）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3149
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3149 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3149 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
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

run_go_test() { # <label> <run-regex> <logfile> [extra test args...]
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
    ARTIFACT="$OUT_DIR/R1-conflict-cache-restore.txt"
    test_db_env
    info "PRE_REF=$PRE_REF FIX_REF=$(git rev-parse "$FIX_REF")"

    # --- 修前红样：只把 handler 换回 PRE_REF（测试夹具保持修后版本）。
    mkdir -p "$WORK/pre/backend/handlers"
    if ! git show "${PRE_REF}:backend/handlers/merchant_member.go" > "$WORK/pre/backend/handlers/merchant_member.go" 2>/dev/null; then
      echo "ERROR: cannot read ${PRE_REF}:backend/handlers/merchant_member.go" >&2
      MODE_FAIL=1
    else
      printf '{"Replace":{"%s":"%s"}}' \
        "$REPO/backend/handlers/merchant_member.go" \
        "$WORK/pre/backend/handlers/merchant_member.go" > "$WORK/overlay.json"
      run_go_test "PRETEST" '^TestMerchantAddMemberConflictCacheRestore3149$' "$WORK/red.log" \
        -overlay "$WORK/overlay.json" || true
    fi
    RED_STATUS="$(pick ADD_STATUS "$WORK/red.log.clean" -1)"
    RED_ACTIVE="$(pick USER_STATUS_ACTIVE "$WORK/red.log.clean" -1)"
    RED_DELETED="$(pick USER_DELETED_NULL "$WORK/red.log.clean" -1)"
    RED_NAME="$(pick USER_NAME_OK "$WORK/red.log.clean" -1)"
    RED_EMAIL="$(pick USER_EMAIL_OK "$WORK/red.log.clean" -1)"
    RED_PHONE="$(pick USER_PHONE_OK "$WORK/red.log.clean" -1)"

    # --- 修后绿样（同一用例，同一夹具）。
    run_go_test "GREENTEST" '^TestMerchantAddMemberConflictCacheRestore3149$' "$WORK/green.log"; GREEN_RC=$?
    GREEN_STATUS="$(pick ADD_STATUS "$WORK/green.log.clean" -1)"
    GREEN_CODE="$(pick ADD_CODE "$WORK/green.log.clean" -1)"
    GREEN_MEMBERS="$(pick MEMBERS "$WORK/green.log.clean" -1)"
    GREEN_ACTIVE="$(pick USER_STATUS_ACTIVE "$WORK/green.log.clean" -1)"
    GREEN_DELETED="$(pick USER_DELETED_NULL "$WORK/green.log.clean" -1)"
    GREEN_NAME="$(pick USER_NAME_OK "$WORK/green.log.clean" -1)"
    GREEN_EMAIL="$(pick USER_EMAIL_OK "$WORK/green.log.clean" -1)"
    GREEN_PHONE="$(pick USER_PHONE_OK "$WORK/green.log.clean" -1)"

    R1_OK=1
    check RED_ADD_STATUS 201 "$RED_STATUS" || R1_OK=0
    check RED_USER_STATUS_ACTIVE 0 "$RED_ACTIVE" || R1_OK=0
    check RED_USER_DELETED_NULL 0 "$RED_DELETED" || R1_OK=0
    check RED_USER_NAME_OK 0 "$RED_NAME" || R1_OK=0
    check RED_USER_EMAIL_OK 0 "$RED_EMAIL" || R1_OK=0
    check RED_USER_PHONE_OK 0 "$RED_PHONE" || R1_OK=0
    check GREEN_ADD_STATUS 201 "$GREEN_STATUS" || R1_OK=0
    check GREEN_ADD_CODE 20100 "$GREEN_CODE" || R1_OK=0
    check GREEN_MEMBERS 1 "$GREEN_MEMBERS" || R1_OK=0
    check GREEN_USER_STATUS_ACTIVE 1 "$GREEN_ACTIVE" || R1_OK=0
    check GREEN_USER_DELETED_NULL 1 "$GREEN_DELETED" || R1_OK=0
    check GREEN_USER_NAME_OK 1 "$GREEN_NAME" || R1_OK=0
    check GREEN_USER_EMAIL_OK 1 "$GREEN_EMAIL" || R1_OK=0
    check GREEN_USER_PHONE_OK 1 "$GREEN_PHONE" || R1_OK=0
    [ "$GREEN_RC" = "0" ] || { info "MISMATCH green test exit=$GREEN_RC"; R1_OK=0; }

    emit RED_ADD_STATUS "$RED_STATUS"
    emit RED_USER_STATUS_ACTIVE "$RED_ACTIVE"
    emit RED_USER_DELETED_NULL "$RED_DELETED"
    emit RED_USER_NAME_OK "$RED_NAME"
    emit RED_USER_EMAIL_OK "$RED_EMAIL"
    emit RED_USER_PHONE_OK "$RED_PHONE"
    emit GREEN_ADD_STATUS "$GREEN_STATUS"
    emit GREEN_ADD_CODE "$GREEN_CODE"
    emit GREEN_MEMBERS "$GREEN_MEMBERS"
    emit GREEN_USER_STATUS_ACTIVE "$GREEN_ACTIVE"
    emit GREEN_USER_DELETED_NULL "$GREEN_DELETED"
    emit GREEN_USER_NAME_OK "$GREEN_NAME"
    emit GREEN_USER_EMAIL_OK "$GREEN_EMAIL"
    emit GREEN_USER_PHONE_OK "$GREEN_PHONE"
    emit R1_OK "$R1_OK"
    [ "$R1_OK" = "1" ] || MODE_FAIL=1
    ;;

  r2)
    ARTIFACT="$OUT_DIR/R2-no-bleed.txt"
    test_db_env
    run_go_test "GOTEST" '^TestMerchantAddMemberConflictNoBleed3149$' "$WORK/r2.log"; RC=$?
    ADD_STATUS="$(pick ADD_STATUS "$WORK/r2.log.clean")"
    MEMBERS="$(pick MEMBERS "$WORK/r2.log.clean")"
    USER_ROWS="$(pick USER_ROWS "$WORK/r2.log.clean")"
    CREATE_CALLS="$(pick IAM_CREATE_CALLS "$WORK/r2.log.clean")"
    DECOY_NAME="$(pick DECOY_NAME_UNCHANGED "$WORK/r2.log.clean")"
    DECOY_STATUS="$(pick DECOY_STATUS_UNCHANGED "$WORK/r2.log.clean")"
    ANCHOR="$(pick ANCHOR_UNCHANGED "$WORK/r2.log.clean")"

    R2_OK=1
    check ADD_STATUS 201 "$ADD_STATUS" || R2_OK=0
    check MEMBERS 1 "$MEMBERS" || R2_OK=0
    check USER_ROWS 1 "$USER_ROWS" || R2_OK=0
    check IAM_CREATE_CALLS 0 "$CREATE_CALLS" || R2_OK=0
    check DECOY_NAME_UNCHANGED 1 "$DECOY_NAME" || R2_OK=0
    check DECOY_STATUS_UNCHANGED 1 "$DECOY_STATUS" || R2_OK=0
    check ANCHOR_UNCHANGED 1 "$ANCHOR" || R2_OK=0
    [ "$RC" = "0" ] || { info "MISMATCH test exit=$RC"; R2_OK=0; }

    emit ADD_STATUS "$ADD_STATUS"
    emit MEMBERS "$MEMBERS"
    emit USER_ROWS "$USER_ROWS"
    emit IAM_CREATE_CALLS "$CREATE_CALLS"
    emit DECOY_NAME_UNCHANGED "$DECOY_NAME"
    emit DECOY_STATUS_UNCHANGED "$DECOY_STATUS"
    emit ANCHOR_UNCHANGED "$ANCHOR"
    emit R2_OK "$R2_OK"
    [ "$R2_OK" = "1" ] || MODE_FAIL=1
    ;;

  r3)
    ARTIFACT="$OUT_DIR/R3-build-neighbors.txt"
    test_db_env
    (
      cd "$REPO/backend" || exit 2
      heavy go build ./...
    ) > "$WORK/build.log" 2>&1
    BUILD_EXIT=$?
    strip_ansi "$WORK/build.log" | grep -v '^\[heavy-lock\]' | tail -8 | sed 's/^/# BUILD /' | tee -a "$BODY"
    if [ "$BUILD_EXIT" -ne 0 ]; then
      strip_ansi "$WORK/build.log" | tail -30 >&2
    fi

    (
      cd "$REPO/backend" || exit 2
      heavy go test ./handlers ./services -run '^$' -count=1
    ) > "$WORK/smoke.log" 2>&1
    COMPILE_SMOKE_EXIT=$?
    strip_ansi "$WORK/smoke.log" | grep -v '^\[heavy-lock\]' | grep -E '^(FAIL|ok|---|# )' | tail -8 | sed 's/^/# SMOKE /' | tee -a "$BODY"
    if [ "$COMPILE_SMOKE_EXIT" -ne 0 ]; then
      strip_ansi "$WORK/smoke.log" | tail -30 >&2
    fi

    NEIGHBOR_RE='^(TestMerchantAddMemberAnchor3136|TestMerchantAddMemberRetry3136|TestMerchantAddMemberResumeScope3136|TestMerchantAddMemberFailure3136|TestMerchantMembers_AddAnchoredToMerchantOrg_2274|TestMerchantAddMemberCrossTenantBlocked_2428)$'
    run_go_test "NEIGHBOR" "$NEIGHBOR_RE" "$WORK/neighbor.log"; NEIGHBOR_RC=$?
    NEIGHBOR_TOTAL="$(grep -cE '^[[:space:]]*--- (PASS|FAIL): [A-Za-z0-9_]+' "$WORK/neighbor.log.clean" 2>/dev/null || true)"
    NEIGHBOR_TOTAL="${NEIGHBOR_TOTAL:-0}"
    NEIGHBOR_PASS="$(grep -oE '^[[:space:]]*--- PASS: [A-Za-z0-9_]+' "$WORK/neighbor.log.clean" 2>/dev/null \
      | sed 's/^[[:space:]]*--- PASS: //' | sort -u | grep -c . || true)"
    NEIGHBOR_PASS="${NEIGHBOR_PASS:-0}"

    # 结构闸：被修的恢复谓词不得再出现 `existingLocal.ID, tenantID`（只统计本单改的那一处；
    # RemoveMember 的 `userID, anchor` 是正确锚过滤，不纳入）。
    RESTORE_TENANT_FILTERS="$(grep -c 'existingLocal.ID, tenantID' "$REPO/backend/handlers/merchant_member.go" 2>/dev/null || true)"
    RESTORE_TENANT_FILTERS="${RESTORE_TENANT_FILTERS:-0}"

    R3_OK=1
    check BUILD_EXIT 0 "$BUILD_EXIT" || R3_OK=0
    check COMPILE_SMOKE_EXIT 0 "$COMPILE_SMOKE_EXIT" || R3_OK=0
    check NEIGHBOR_TOTAL 6 "$NEIGHBOR_TOTAL" || R3_OK=0
    check NEIGHBOR_PASS 6 "$NEIGHBOR_PASS" || R3_OK=0
    check RESTORE_TENANT_FILTERS 0 "$RESTORE_TENANT_FILTERS" || R3_OK=0
    [ "$NEIGHBOR_RC" = "0" ] || { info "MISMATCH neighbor test exit=$NEIGHBOR_RC"; R3_OK=0; }

    emit BUILD_EXIT "$BUILD_EXIT"
    emit COMPILE_SMOKE_EXIT "$COMPILE_SMOKE_EXIT"
    emit NEIGHBOR_TOTAL "$NEIGHBOR_TOTAL"
    emit NEIGHBOR_PASS "$NEIGHBOR_PASS"
    emit RESTORE_TENANT_FILTERS "$RESTORE_TENANT_FILTERS"
    emit R3_OK "$R3_OK"
    [ "$R3_OK" = "1" ] || MODE_FAIL=1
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
