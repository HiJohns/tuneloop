#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3318.sh — evidence runner for #3318
#   商户创建（POST /api/merchants）本地写单元原子化：5xx ⇒ 无 merchants 行
#
# 用法：bash scripts/verify-3318.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3318/R1-mirror-write-failure.txt
#       `users` 管理员镜像写失败 → 500/50000 + 商户行 0 + 镜像未改；
#       同用例内以「旧顺序手工复现」作常驻判别力控制（OLD_ORDER_LEAKS=1）。
#   r2  docs/evidence/3318/R2-insert-failure.txt
#       `merchants` 插入失败 → 500/50000 + 商户行 0 + 镜像随事务回滚。
#   r3  docs/evidence/3318/R3-retry.txt
#       第一次失败（注入）→ 撤销注入 → 同名重试 201/20100、复用 IAM 同名组织。
#   r4  docs/evidence/3318/R4-normal-regression.txt
#       正常创建不变（201/20100、镜像字段、deferred_roles 形状）+ #2819 三例回归。
#   r5  docs/evidence/3318/R5-structure-build.txt
#       静态结构守卫（事务块包住两个本地写、成功响应是最后一处）+ `go build ./...`。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact（其余行未落盘时对账必然 FAIL，属预期）。
#   * 重命令（go test / go build）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
# `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），脚本不写死主机名；数据库不可达时
# `go test` 直接非 0（禁 skip），不静默判绿。
#
# 产物生成顺序：`verify_lib_finish` 对账**全部**合同行，兄弟产物未落盘时本行末行
# 必然 `RESULT: FAIL`（预期）。推荐顺序 r1 → … → r5，然后再跑一遍（幂等）。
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

ISSUE=3318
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
FIX_COMMIT_PIN="576e320e2fac02c9ca0974afc779f1da4d412e25"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3168/#3315 同口径），绝不连开发库。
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

# provenance 首行逐字写入 artifact。dirty 只统计**产品代码**改动：
# verify_lib_provenance 会把 docs/evidence/<N>/* 的自我重写也算进去，导致
# 「同一棵树、先跑的产物 dirty=false、后跑的 dirty=true」——用本脚本声明的
# repo_dirty（排除 docs/evidence 与 tmp）口径，产物之间才自洽。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3318 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3318 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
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

# tokens_plain <logfile> <NAME> [<NAME> ...]
tokens_plain() {
  local log="$1"
  shift
  local name value
  for name in "$@"; do
    value="$(pick "$name" "$log")"
    emit "$name" "$value"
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
    ARTIFACT="$OUT_DIR/R1-mirror-write-failure.txt"
    test_db_env
    run_go_test "R1" ./handlers '^TestCreateMerchant3318_MirrorWriteFailureLeavesNoMerchant$' "$WORK/r1.log" || MODE_FAIL=1
    info "R1 邀请分支（pending 管理员，本地镜像行 id=L/iam_sub=U）+ users 镜像 update 注入失败 → 非 2xx 不得留下 merchants 行"
    info "OLD_ORDER_LEAKS=1 是同用例内的判别力控制：按旧顺序（先插入 → 同一注入失败）必然残留 1 行"
    tokens_plain "$WORK/r1.log" HTTP_STATUS CODE MERCHANT_ROWS MIRROR_ORG_ID_EMPTY \
      MESSAGE_PERSIST_ROLES FIXTURE_INJECTED_ERROR OLD_ORDER_LEAKS
    finish_artifact "$ARTIFACT"
    ;;
  r2)
    ARTIFACT="$OUT_DIR/R2-insert-failure.txt"
    test_db_env
    run_go_test "R2" ./handlers '^TestCreateMerchant3318_MerchantInsertFailureRollsBackMirror$' "$WORK/r2.log" || MODE_FAIL=1
    info "R2 merchants 插入注入失败 → 500/50000 + 商户行 0 + users 镜像随同一事务回滚"
    tokens_plain "$WORK/r2.log" HTTP_STATUS MERCHANT_ROWS MIRROR_ROLLED_BACK MESSAGE_CREATE_MERCHANT
    finish_artifact "$ARTIFACT"
    ;;
  r3)
    ARTIFACT="$OUT_DIR/R3-retry.txt"
    test_db_env
    run_go_test "R3" ./handlers '^TestCreateMerchant3318_RetryAfterFailureSucceeds$' "$WORK/r3.log" || MODE_FAIL=1
    info "R3 第一次失败（注入）→ 撤销注入 → 同名重试：IAM 同名组织被复用（name conflict 补偿），落 1 行"
    tokens_plain "$WORK/r3.log" ATTEMPT1_STATUS ATTEMPT1_ROWS ATTEMPT2_STATUS ATTEMPT2_CODE \
      RETRY_ROWS IAM_ORG_REUSED MIRROR_APPLIED DEFERRED_ROLES
    finish_artifact "$ARTIFACT"
    ;;
  r4)
    ARTIFACT="$OUT_DIR/R4-normal-regression.txt"
    test_db_env
    run_go_test "R4" ./handlers '^TestCreateMerchant3318_NormalCreateUnchanged$' "$WORK/r4.log" || MODE_FAIL=1
    run_go_test "R4REGRESSION" ./handlers '^TestCreateMerchant2819' "$WORK/r4-2819.log"
    regression_rc=$?
    [ "$regression_rc" = "0" ] || MODE_FAIL=1
    info "R4 正常创建口径不变；REGRESSION_2819_EXIT = go test -run '^TestCreateMerchant2819' 的退出码"
    tokens_plain "$WORK/r4.log" NORMAL_STATUS NORMAL_CODE NORMAL_ROWS \
      MIRROR_ROLE_MERCHANT_ADMIN MIRROR_ROLES_EXACT MIRROR_STATUS_PENDING
    emit REGRESSION_2819_EXIT "$regression_rc"
    finish_artifact "$ARTIFACT"
    ;;
  r5)
    ARTIFACT="$OUT_DIR/R5-structure-build.txt"
    test_db_env
    run_go_test "R5" ./handlers '^TestCreateMerchant3318_LocalWriteUnitStructure$' "$WORK/r5.log" || MODE_FAIL=1
    (
      cd "$REPO/backend" || exit 2
      heavy go build ./...
    ) > "$WORK/r5-build.log" 2>&1
    build_rc=$?
    [ "$build_rc" = "0" ] || MODE_FAIL=1
    info "R5 结构守卫（go/ast 读真实 merchant.go）：事务块同时包住 users 镜像写与 merchants 插入；201 是最后一处响应"
    info "BUILD_RC = (cd backend && go build ./...) 的退出码"
    tokens_plain "$WORK/r5.log" STRUCT_TX_WRAPS_LOCAL_WRITES STRUCT_SUCCESS_LAST
    emit BUILD_RC "$build_rc"
    finish_artifact "$ARTIFACT"
    ;;
esac
