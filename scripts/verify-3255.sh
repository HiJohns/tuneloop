#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3255.sh — evidence runner for #3255
#   Owner 与 Admin 拆分（owner ⊃ admin）：网点/加盟级 OWNER 继承 site_admin、
#   网点成员改/删的目标侧 owner 守卫、商户转让 `owner ⇒ admin` 不变量、
#   存量 OWNER 只读巡检。
#
# 用法：bash scripts/verify-3255.sh <r1..r6|selfcheck>
#   r1  docs/evidence/3255/R1-transfer-invariant.txt   商户转让 owner ⇒ admin（400/40002，IAM=0）
#   r2  docs/evidence/3255/R2-site-owner-guard.txt     网点改/删 OWNER → 403/40303 + 0 IAM 写
#   r3  docs/evidence/3255/R3-owner-admin-derive.txt   GetBusinessRole / DeriveRoles 按级别继承
#   r4  docs/evidence/3255/R4-owner-inventory.txt      存量 OWNER 只读巡检（fixture 模式）
#   r5  docs/evidence/3255/R5-docs.txt                 文档口径与实现一致（静态）
#   r6  docs/evidence/3255/R6-regression.txt           既有商户 owner 守卫 + 普通网点成员回归
#
# 约定（#3046 / #3255 D7）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 一次性测试库 127.0.0.1:15433 / tuneloop_test_3255（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * P20 边界：只跑 `-run` 定向用例，禁止全量套件。
#   * 合同对账是全套（r1..r6 产物齐备）后才全绿：首次 pass 生成全部产物，
#     再跑一次让每个产物都带 `RESULT: PASS`（runner 幂等）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
    r1|r2|r3|r4|r5|r6|selfcheck) ;;
    *)
        sed -n '3,26p' "$0" | sed 's/^# \{0,1\}//' >&2
        exit 2
        ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3255
OUT_DIR="$REPO/docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" "$REPO/tmp"

if [ "$MODE" = "selfcheck" ]; then
    verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
    verify_lib_finish "$ISSUE"
    exit $?
fi

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3255}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3255}"
# 构建缓存放家目录：部分机器的 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3255}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE" "$REPO/tmp"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
    FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null || {
    echo "FATAL: FIX_REF=$FIX_SHA 不是 HEAD($HEAD_SHA) 的祖先" >&2
    exit 3
}
prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"

RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; echo "ASSERT_FAIL: $*" >&2; RC=1; }

expect_token() { # KEY EXPECTED
    local key=$1 want=$2 got
    got="$(grep -E "^${key}=" "$LOG" | tail -1 | cut -d= -f2-)"
    if [ "$got" != "$want" ]; then
        fail "${key}=${got:-<missing>} (want $want)"
    fi
}

heavy() {
    if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

# extract_tokens <raw-log> — 只取行尾的机器 token（t.Logf / fmt.Printf 两种形态）。
extract_tokens() {
    sed -n 's/.*\b\([A-Z][A-Z0-9_]*=[0-9][0-9]*\)[[:space:]]*$/\1/p' "$1" | awk '!seen[$0]++'
}

# run_go <pkg> <test-regex> <label>
run_go() {
    local pkg=$1 regex=$2 label=$3
    local raw="$WORK/${label}.log"
    ( cd "$REPO/backend" && heavy go test "$pkg" -count=1 -v -run "^${regex}\$" ) > "$raw" 2>&1
    local test_rc=$?
    extract_tokens "$raw" >> "$LOG"
    note "${label}_TEST_EXIT=$test_rc"
    if [ "$test_rc" != "0" ]; then
        fail "契约用例 ${regex} 未通过（见 ${label}_TEST_EXIT）"
        tail -40 "$raw" >> "$LOG"
    fi
    expect_token "${label}_TEST_EXIT" 0
}

finish() { # artifact-name
    local art="$OUT_DIR/$1" lib_rc=0 provline
    provline="$(prov)" || { echo "ERROR: provenance failed (FIX_REF=$FIX_SHA)" >&2; exit 2; }
    { printf '%s\n' "$provline"; printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"; cat "$LOG"; } > "$art"
    if [ "$RC" = "0" ]; then
        verify_lib_finish "$ISSUE" | tee -a "$art"
        lib_rc=${PIPESTATUS[0]}
    else
        printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$art"
        verify_lib_result fail | tee -a "$art"
        lib_rc=1
    fi
    echo "ARTIFACT=$art"
    if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
        echo "RESULT: FAIL ($MODE rc=$RC lib=$lib_rc)" >&2
        exit 1
    fi
    echo "RESULT: PASS ($MODE)"
}

case "$MODE" in

r1)
    run_go ./handlers 'TestTransferOwnershipTargetMustBeAdmin3255' L1
    expect_token TRANSFER_TARGET_NOT_ADMIN_STATUS 400
    expect_token TRANSFER_TARGET_NOT_ADMIN_CODE 40002
    expect_token TRANSFER_TARGET_NOT_ADMIN_IAM 0
    expect_token TRANSFER_TARGET_NOT_ADMIN_LOCAL_UNCHANGED 1
    expect_token TRANSFER_TARGET_ADMIN_STATUS 200
    expect_token TRANSFER_TARGET_ADMIN_OWNER_MOVED 1
    finish "R1-transfer-invariant.txt"
    ;;

r2)
    run_go ./handlers 'TestSiteOwnerGuard3255' L2
    expect_token SITE_UPDATE_OWNER_STATUS 403
    expect_token SITE_UPDATE_OWNER_CODE 40303
    expect_token SITE_UPDATE_OWNER_MSG_OK 1
    expect_token SITE_UPDATE_OWNER_IAM_WRITES 0
    expect_token SITE_UPDATE_OWNER_LOCAL_UNCHANGED 1
    expect_token SITE_REMOVE_OWNER_STATUS 403
    expect_token SITE_REMOVE_OWNER_IAM_UNBIND 0
    expect_token SITE_REMOVE_OWNER_LOCAL_UNCHANGED 1
    expect_token SITE_OWNER_LOOKUP_SKIPPED_FOR_NON_ADMIN 1
    finish "R2-site-owner-guard.txt"
    ;;

r3)
    run_go ./middleware 'TestOwnerImpliesAdmin3255' L3A
    run_go ./services 'TestDeriveRolesOwnerByLevel3255' L3B
    expect_token OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN 1
    expect_token OWNER_MERCHANT_BUSINESS_ROLE_MERCHANT_ADMIN 1
    expect_token OWNER_IS_ADMIN_SUBSET 1
    expect_token DERIVE_OWNER_SITE_SITE_ADMIN 1
    expect_token DERIVE_OWNER_FRANCHISE_SITE_ADMIN 1
    expect_token DERIVE_OWNER_MERCHANT_MERCHANT_ADMIN 1
    finish "R3-owner-admin-derive.txt"
    ;;

r4)
    note "=== 存量 OWNER 只读巡检（fixture 模式，不触库） ==="
    if ! bash "$REPO/scripts/owner-compliance-report.sh" \
        --fixture "$OUT_DIR/owners-fixture.tsv" --report >> "$LOG" 2>&1; then
        fail "owner-compliance-report.sh 执行失败"
    fi
    expect_token OWNER_ROWS 3
    expect_token ADMIN_COMPLIANT 2
    expect_token ADMIN_NON_COMPLIANT 1
    expect_token PLATFORM_OWNER_ROWS 1
    expect_token NON_COMPLIANT_LISTED 1
    expect_token READONLY 1
    expect_token DB_WRITES 0
    finish "R4-owner-inventory.txt"
    ;;

r5)
    PERM_DOC="$REPO/docs/spec/permissions.md"
    API_DOC="$REPO/docs/spec/api/api.md"
    note "=== R5 文档口径（静态断言） ==="

    implies=0
    if grep -q 'owner ⊃ admin' "$PERM_DOC"; then implies=1; fi
    note "DOC_OWNER_IMPLIES_ADMIN=${implies}"

    guard=0
    if grep -q '40303' "$PERM_DOC" && grep -q '该成员是本组织负责人，请先完成负责人移交' "$PERM_DOC"; then guard=1; fi
    note "DOC_OWNER_GUARD_403=${guard}"

    transfer=0
    if grep -q '目标必须已是\|必须已是.*merchant_admin\|必须已是 `merchant_admin`' "$API_DOC"; then transfer=1; fi
    note "DOC_TRANSFER_TARGET_ADMIN=${transfer}"

    site_msg=0
    if grep -q '该成员是本组织负责人，请先完成负责人移交' "$API_DOC"; then site_msg=1; fi
    note "DOC_SITE_OWNER_MSG=${site_msg}"

    expect_token DOC_OWNER_IMPLIES_ADMIN 1
    expect_token DOC_OWNER_GUARD_403 1
    expect_token DOC_TRANSFER_TARGET_ADMIN 1
    expect_token DOC_SITE_OWNER_MSG 1
    finish "R5-docs.txt"
    ;;

r6)
    run_go ./handlers 'TestMerchantOwnerGuardRegression3255' L6A
    run_go ./handlers 'TestSitePlainMemberUnaffected3255' L6B
    expect_token MERCHANT_OWNER_UPDATE_STATUS 400
    expect_token MERCHANT_OWNER_REMOVE_STATUS 403
    expect_token SITE_PLAIN_UPDATE_STATUS 200
    expect_token SITE_PLAIN_REMOVE_STATUS 200
    finish "R6-regression.txt"
    ;;
esac
