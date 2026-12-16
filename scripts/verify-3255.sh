#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3255.sh — evidence runner for #3255 (Rev 2)
#   Owner 与 Admin 拆分（owner ⊃ admin）：网点/加盟级 OWNER 继承 site_admin、
#   网点成员改/删的目标侧 owner 守卫、商户转让 `owner ⇒ admin` 不变量、
#   存量 OWNER 只读巡检。
#
# 用法：bash scripts/verify-3255.sh <r1..r6|selfcheck>
#   r1  docs/evidence/3255/R1-transfer-invariant.txt   商户转让 owner ⇒ admin（400/40002，IAM=0）
#   r2  docs/evidence/3255/R2-site-owner-guard.txt     网点改/删 OWNER → 403/40303 + 0 IAM 写
#   r3  docs/evidence/3255/R3-owner-admin-derive.txt   GetBusinessRole / DeriveRoles 按级别继承
#   r4  docs/evidence/3255/R4-owner-inventory.txt      存量 OWNER 只读巡检（真实库 + fixture + legacy 缺陷版）
#   r5  docs/evidence/3255/R5-docs.txt                 文档口径与实现一致（静态）
#   r6  docs/evidence/3255/R6-regression.txt           既有商户 owner 守卫 + 普通网点成员 + 回滚判据
#
# 约定（#3046 / #3255 Rev 2 D7）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 每个 rN 在**同一 artifact** 内含两段：绿色段（fix 提交）+ 缺陷版段
#     （R1/R2/R3/R5/R6 用 docs/evidence/3255/negatives/R<n>.patch 应用到
#     tmp/wt-3255-neg-<n> 后实测；R4 的缺陷版由 `git log --reverse` 取首个引入
#     巡检脚本的提交、`git show` 出 legacy 脚本后实测，D-13）；
#     缺陷版 token 统一 `NEG_` 前缀（R4 的 legacy 段用 `NEG_LEGACY_`）。
#   * r4 的绿色段走**真实只读 DB**（$OWNER_AUDIT_DSN 优先，否则 --prerelease 经
#     ssh ${OWNER_AUDIT_SSH_HOST:-cadenza}）；两条通道都不可用 → exit 2（不产出 PASS）。
#     fixture 段只作分类器单测（token 统一 `FIXTURE_`），不得替代存量巡检。
#   * 一次性测试库 127.0.0.1:15433 / tuneloop_test_3255（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * P20 边界：只跑 `-run` 定向用例，禁止全量套件。
#   * 合同对账是全套（r1..r6 产物齐备）后才全绿：首次 pass 生成全部产物，
#     再跑一次让每个产物都带 `RESULT: PASS`（runner 幂等）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="e13909db83d5622d585ba80e3511886858bf9e0f"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
LEGACY_COMMIT_PIN="b3c04472778a4550e68c92e169003294e0796443"
git rev-parse --verify "${LEGACY_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: LEGACY_COMMIT_PIN not resolvable: $LEGACY_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
    r1|r2|r3|r4|r5|r6|selfcheck) ;;
    *)
        sed -n '3,30p' "$0" | sed 's/^# \{0,1\}//' >&2
        exit 2
        ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3255
OUT_DIR="$REPO/docs/evidence/$ISSUE"
NEG_DIR="$OUT_DIR/negatives"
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
    FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null || {
    echo "FATAL: FIX_REF=$FIX_SHA 不是 HEAD($HEAD_SHA) 的祖先" >&2
    exit 3
}
prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
NEG_WT=""
cleanup() {
    if [ -n "$NEG_WT" ] && [ -e "$NEG_WT" ]; then
        git -C "$REPO" worktree remove --force "$NEG_WT" >/dev/null 2>&1 || rm -rf "$NEG_WT"
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT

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

# run_go <pkg> <test-regex> <label> — 绿色段：断言必须全部通过。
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

# neg_worktree <n> — 在 tmp/wt-3255-neg-<n>（detached @ HEAD）应用缺陷版补丁。
neg_worktree() {
    local n=$1 patch="$NEG_DIR/R$1.patch"
    [ -f "$patch" ] || { echo "FATAL: missing negative patch: $patch" >&2; exit 2; }
    NEG_WT="$REPO/tmp/wt-3255-neg-$n"
    if [ -e "$NEG_WT" ]; then
        git -C "$REPO" worktree remove --force "$NEG_WT" >/dev/null 2>&1 || rm -rf "$NEG_WT"
    fi
    git -C "$REPO" worktree add --detach "$NEG_WT" "$HEAD_SHA" >/dev/null 2>&1 || {
        echo "FATAL: cannot create negative worktree $NEG_WT" >&2
        exit 2
    }
    if ! git -C "$NEG_WT" apply --whitespace=nowarn "$patch"; then
        echo "FATAL: negative patch does not apply: $patch" >&2
        exit 2
    fi
}

neg_cleanup() {
    if [ -n "$NEG_WT" ] && [ -e "$NEG_WT" ]; then
        git -C "$REPO" worktree remove --force "$NEG_WT" >/dev/null 2>&1 || rm -rf "$NEG_WT"
    fi
    NEG_WT=""
}

# neg_go <n> <pkg> <test-regex> <label> — 缺陷版段：测试**预期失败**，只收 token。
neg_go() {
    local n=$1 pkg=$2 regex=$3 label=$4
    local raw="$WORK/neg${n}-${label}.log"
    ( cd "$NEG_WT/backend" && heavy go test "$pkg" -count=1 -v -run "^${regex}\$" ) > "$raw" 2>&1
    local test_rc=$?
    note "NEG_${label}_TEST_EXIT=$test_rc"
    extract_tokens "$raw" | sed 's/^/NEG_/' >> "$LOG"
}

# doc_tokens <repo-dir> — R5 静态文档口径（绿色段与缺陷版段共用）。
doc_tokens() {
    local dir=$1 perm api implies=0 guard=0 transfer=0 site_msg=0
    perm="$dir/docs/spec/permissions.md"
    api="$dir/docs/spec/api/api.md"
    grep -q 'owner ⊃ admin' "$perm" && implies=1
    grep -q '40303' "$perm" && grep -q '该成员是本组织负责人，请先完成负责人移交' "$perm" && guard=1
    grep -q '目标必须已是\|必须已是.*merchant_admin\|必须已是 `merchant_admin`' "$api" && transfer=1
    grep -q '该成员是本组织负责人，请先完成负责人移交' "$api" && site_msg=1
    printf 'DOC_OWNER_IMPLIES_ADMIN=%d\n' "$implies"
    printf 'DOC_OWNER_GUARD_403=%d\n' "$guard"
    printf 'DOC_TRANSFER_TARGET_ADMIN=%d\n' "$transfer"
    printf 'DOC_SITE_OWNER_MSG=%d\n' "$site_msg"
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
    note "=== 缺陷版 R1.patch（去掉 owner ⇒ admin 前置校验）==="
    neg_worktree 1
    neg_go 1 ./handlers 'TestTransferOwnershipTargetMustBeAdmin3255' L1
    neg_cleanup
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
    note "=== 缺陷版 R2.patch（guardSiteOwnerTarget 恒 true）==="
    neg_worktree 2
    neg_go 2 ./handlers 'TestSiteOwnerGuard3255' L2
    neg_cleanup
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
    note "=== 缺陷版 R3.patch（回退 iam.go 插入点与 deriveByRelation）==="
    neg_worktree 3
    neg_go 3 ./middleware 'TestOwnerImpliesAdmin3255' L3A
    neg_go 3 ./services 'TestDeriveRolesOwnerByLevel3255' L3B
    neg_cleanup
    finish "R3-owner-admin-derive.txt"
    ;;

r4)
    note "=== 存量 OWNER 只读巡检（真实 IAM 库）==="
    DB_ARGS=()
    if [ -n "${OWNER_AUDIT_DSN:-}" ]; then
        DB_ARGS=(--dsn "$OWNER_AUDIT_DSN")
    else
        DB_ARGS=(--prerelease)
    fi
    note "QUERY_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    if ! bash "$REPO/scripts/owner-compliance-report.sh" "${DB_ARGS[@]}" --report \
        > "$WORK/r4-db.out" 2> "$WORK/r4-db.err"; then
        sed 's/^/  /' "$WORK/r4-db.err" >&2
        echo "FATAL: R4 real DB channel unavailable (OWNER_AUDIT_DSN or ssh ${OWNER_AUDIT_SSH_HOST:-cadenza})" >&2
        exit 2
    fi
    cat "$WORK/r4-db.err" >> "$LOG"
    extract_tokens "$WORK/r4-db.out" >> "$LOG"
    note "R4_DB_SOURCE=$([ -n "${OWNER_AUDIT_DSN:-}" ] && echo dsn || echo prerelease)"
    expect_token OWNER_ROWS 2
    expect_token ADMIN_COMPLIANT 2
    expect_token ADMIN_NON_COMPLIANT 0
    expect_token PLATFORM_OWNER_ROWS 1
    expect_token SITE_OWNER_ROWS 0
    expect_token NON_COMPLIANT_ROWS 0
    expect_token NON_COMPLIANT_LISTED 1
    expect_token ROWS_READ 3
    expect_token READONLY 1
    expect_token DB_WRITES 0

    note "=== 静态反证（源码形态）==="
    note "TYPE_COLUMN_USED=$(grep -c 'o\.type' "$REPO/scripts/owner-compliance-report.sh" 2>/dev/null || true)"
    js=0
    grep -q 'jsonb_array_elements_text' "$REPO/scripts/owner-compliance-report.sh" && js=1
    note "JSONB_ELEMENTS_SQL=${js}"
    note "IFS_TAB_READ_USED=$(grep -c "IFS=\\$'\\\\t'" "$REPO/scripts/owner-compliance-report.sh" 2>/dev/null || true)"
    expect_token TYPE_COLUMN_USED 0
    expect_token JSONB_ELEMENTS_SQL 1
    expect_token IFS_TAB_READ_USED 0

    note "=== 分类器 fixture（DB 同形输入，仅负例/单测）==="
    if ! bash "$REPO/scripts/owner-compliance-report.sh" \
        --fixture "$OUT_DIR/owners-fixture.tsv" --report > "$WORK/r4-fixture.out" 2>&1; then
        cat "$WORK/r4-fixture.out" >> "$LOG"
        fail "owner-compliance-report.sh --fixture 执行失败"
    fi
    extract_tokens "$WORK/r4-fixture.out" | sed 's/^/FIXTURE_/' >> "$LOG"
    note "FIXTURE_DETAIL_LINES=$(grep -c '^NON_COMPLIANT_ROW=' "$WORK/r4-fixture.out" 2>/dev/null || true)"
    expect_token FIXTURE_OWNER_ROWS 3
    expect_token FIXTURE_ADMIN_COMPLIANT 2
    expect_token FIXTURE_ADMIN_NON_COMPLIANT 1
    expect_token FIXTURE_NON_COMPLIANT_ROWS 1
    expect_token FIXTURE_NON_COMPLIANT_LISTED 1
    expect_token FIXTURE_DETAIL_LINES 1

    note "=== 缺陷版 R4（Rev 1 legacy 脚本，由 git 历史取得；D-13）==="
    legacy_commit="${legacy_commit:-$LEGACY_COMMIT_PIN}"
    [ -n "$legacy_commit" ] || {
        echo "FATAL: cannot locate the commit that introduced scripts/owner-compliance-report.sh" >&2
        exit 2
    }
    note "NEG_LEGACY_SOURCE_COMMIT=${legacy_commit}"
    legacy="$WORK/legacy-owner-compliance-report.sh"
    git show "${legacy_commit}:scripts/owner-compliance-report.sh" > "$legacy" || exit 2
    chmod +x "$legacy"
    # 输入形态 1：organizations.type 为空 → 中间列空（legacy IFS 折叠读取会错位）。
    printf 'cadenza\t\t11111111-1111-4111-8111-000000003251\tOWNER\t["merchant_admin"]\n' \
        > "$WORK/legacy-empty-level.tsv"
    # 输入形态 2：jsonb 文本形态（legacy ::text + 逗号分词恒不命中 merchant_admin）。
    {
        printf 'org_name\torg_level\tuser_id\trelation_role\tfunctional_roles\n'
        printf 'cadenza\tmerchant\t11111111-1111-4111-8111-000000003251\tOWNER\t["merchant_admin"]\n'
        printf '卡丹萨\tmerchant\t11111111-1111-4111-8111-000000003252\tOWNER\t["merchant_admin","site_admin"]\n'
    } > "$WORK/legacy-jsonb.tsv"
    bash "$legacy" --fixture "$WORK/legacy-empty-level.tsv" --report > "$WORK/neg4-empty.out" 2>&1
    note "NEG_LEGACY_EMPTY_LEVEL_EXIT=$?"
    bash "$legacy" --fixture "$WORK/legacy-jsonb.tsv" --report > "$WORK/neg4-jsonb.out" 2>&1
    note "NEG_LEGACY_JSONB_EXIT=$?"
    extract_tokens "$WORK/neg4-jsonb.out" | sed 's/^/NEG_LEGACY_/' >> "$LOG"
    legacy_jsonb_compliant="$(grep -E '^ADMIN_COMPLIANT=' "$WORK/neg4-jsonb.out" | tail -1 | cut -d= -f2-)"
    note "NEG_LEGACY_JSONB_ADMIN_COMPLIANT=${legacy_jsonb_compliant:-missing}"
    neg_cleanup
    finish "R4-owner-inventory.txt"
    ;;

r5)
    note "=== R5 文档口径（静态断言） ==="
    doc_tokens "$REPO" >> "$LOG"
    expect_token DOC_OWNER_IMPLIES_ADMIN 1
    expect_token DOC_OWNER_GUARD_403 1
    expect_token DOC_TRANSFER_TARGET_ADMIN 1
    expect_token DOC_SITE_OWNER_MSG 1
    note "=== 缺陷版 R5.patch（删除转让目标前提段）==="
    neg_worktree 5
    doc_tokens "$NEG_WT" | sed 's/^/NEG_/' >> "$LOG"
    neg_cleanup
    finish "R5-docs.txt"
    ;;

r6)
    run_go ./handlers 'TestMerchantOwnerGuardRegression3255' L6A
    run_go ./handlers 'TestSitePlainMemberUnaffected3255' L6B
    run_go ./handlers 'TestTransferOwnershipLocalSyncFailure_2546' L6C
    expect_token MERCHANT_OWNER_UPDATE_STATUS 400
    expect_token MERCHANT_OWNER_REMOVE_STATUS 403
    expect_token SITE_PLAIN_UPDATE_STATUS 200
    expect_token SITE_PLAIN_REMOVE_STATUS 200
    expect_token ROLLBACK_ADMIN_UID_UNCHANGED 1
    expect_token PROMOTE_ATTEMPTED_AT_LEAST_ONE 1
    expect_token PROMOTE_FAIL_STATUS 500
    expect_token PROMOTE_FAIL_CODE 50000
    note "=== 缺陷版 R6.patch（吞掉 promote 错误 → 事务不回滚）==="
    neg_worktree 6
    neg_go 6 ./handlers 'TestTransferOwnershipLocalSyncFailure_2546' L6C
    neg_cleanup
    finish "R6-regression.txt"
    ;;
esac
