#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3061.sh — evidence runner for #3061
#   邀请角色标签单一出口：`role_label` 按 kind+role 归一，禁止回显英文业务码
#
# 用法：bash scripts/verify-3061.sh <r1|r2|r3>
#   r1  docs/evidence/3061/R1-role-label.txt
#       真实 httptest 生产入口（GET /api/user/invitations/pending、
#       POST /api/sites/:id/invites/send、POST /api/sites/:id/members/apply）
#       + 14 行 kind×role 标签表 + `-overlay` 缺陷注入（红绿）：
#       LABEL_CASES / LABEL_MISMATCH / RAW_CODE_LEAK / PENDING_ROWS /
#       PENDING_LABELS_OK / PENDING_RAW_LEAK / NOTIF_SEND_OK / NOTIF_APPLY_OK /
#       NEG_OLD_MAP_RED / GO_TEST_EXIT
#   r2  docs/evidence/3061/R2-join-modal-render.txt
#       jsdom 真实 `render(` JoinSiteModal（源码零改动）：
#       RENDER_MERCHANT_OK / RENDER_SITE_OK / RENDER_NO_RAW_CODE /
#       VITEST_FAILED / VITEST_EXIT
#   r3  docs/evidence/3061/R3-guard.txt
#       标签单一出口静态守卫（无第二份码表、无英文码兜底、前端无本地映射）：
#       LABEL_TABLE_OWNERS / LOCAL_ROLELABEL_MAP / FRONTEND_INLINE_ROLEMAP / GUARD_OK
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只计算取值。
#   * r1 只用一次性测试库（127.0.0.1:15433 / tuneloop_test_3061），不碰开发库。
#   * 重命令（go test / vitest）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑本单 3 个定向用例 + 一次注入。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="770d0a1cd0e1bcbfade921fee85762e73463cb33"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *)
    sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3061
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# 零用例守卫（#2852/#2918）：GTG_DISABLE 只关闭运行期 `go()` 包装器（重命令经
# heavy-run 的子进程，包装器的 tee 会与锁内日志交错）；判据由下面显式的
# `gtg_verify_log` 承担 —— 「这次到底跑了几个用例」仍由共享实现判定。
GTG_DISABLE=1
# shellcheck disable=SC1091
. "$REPO/scripts/go-test-guard.sh"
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
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# go_token NAME LOG [DEFAULT] — `I3061_TOKEN NAME=value` 的最后一次取值
go_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "I3061_TOKEN ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | sed 's/.*=//')"
  printf '%s\n' "${value:-$fallback}"
}

# vit_token NAME LOG [DEFAULT] — vitest 用例 stdout 里的 `NAME=value`
vit_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "^${name}=[0-9]+$" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

case "$MODE" in
  r1)
    export PATH="/usr/local/go/bin:$PATH"
    export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
    export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
    export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
    export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
    export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3061}"
    export TUNELOOP_DB_SIMPLE_PROTOCOL=1
    export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
    export IAM_SECRET="${IAM_SECRET:-test-secret-3061}"
    export TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
    export GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
    mkdir -p "$TMPDIR" "$GOCACHE"

    TEST_PKG="./handlers"
    TEST_NAME='^(TestInviteRoleLabel3061|TestListMyPendingInvitations3061|TestInviteNotificationLabels3061)$'

    ( cd backend && heavy go test "$TEST_PKG" -run "$TEST_NAME" -count=1 -v ) > "$WORK/main.log" 2>&1
    MAIN_EXIT=$?
    grep -E "I3061_TOKEN|^--- |^ok |^FAIL" "$WORK/main.log" | tail -40

    # 零用例守卫：`-run` 选择器零匹配 / 全 skip 时 go test 仍可能 exit 0。
    GTG_OUT="$(gtg_verify_log "$WORK/main.log" "issue-$ISSUE-r1")"
    GTG_RC=$?
    printf '%s\n' "$GTG_OUT"
    if [ "$GTG_RC" -ne 0 ]; then
      echo "ZERO_CASE_GUARD_FAILED: $GTG_RC"
      MAIN_EXIT="${MAIN_EXIT/#0/1}"
      case "$MAIN_EXIT" in 0) MAIN_EXIT=1 ;; esac
    fi

    emit LABEL_CASES "$(go_token LABEL_CASES "$WORK/main.log" 0)"
    emit LABEL_MISMATCH "$(go_token LABEL_MISMATCH "$WORK/main.log" 1)"
    emit RAW_CODE_LEAK "$(go_token RAW_CODE_LEAK "$WORK/main.log" 1)"
    emit PENDING_ROWS "$(go_token PENDING_ROWS "$WORK/main.log" 0)"
    emit PENDING_LABELS_OK "$(go_token PENDING_LABELS_OK "$WORK/main.log" 0)"
    emit PENDING_RAW_LEAK "$(go_token PENDING_RAW_LEAK "$WORK/main.log" 1)"
    emit NOTIF_APPLY_OK "$(go_token NOTIF_APPLY_OK "$WORK/main.log" 0)"
    emit NOTIF_SEND_OK "$(go_token NOTIF_SEND_OK "$WORK/main.log" 0)"
    emit GO_TEST_EXIT "$MAIN_EXIT"

    # ── 负例注入：把 inviteRoleLabel 退化成「只按 role 解析」（等价修前 role-only 码表）──
    cp backend/handlers/staff_invite.go "$WORK/staff_invite_roleonly.go"
    python3 - "$WORK/staff_invite_roleonly.go" <<'PY'
import sys

path = sys.argv[1]
src = open(path, encoding='utf-8').read()
old = "func inviteRoleLabel(kind, role string) string {\n"
new = ("func inviteRoleLabel(kind, role string) string {\n"
       "\tkind = \"\" // #3061 NEGATIVE INJECTION: role-only resolution (pre-fix behaviour)\n")
assert src.count(old) == 1, 'inviteRoleLabel signature not found exactly once'
open(path, 'w', encoding='utf-8').write(src.replace(old, new, 1))
PY
    printf '{"Replace": {"%s": "%s"}}\n' \
      "$REPO/backend/handlers/staff_invite.go" "$WORK/staff_invite_roleonly.go" > "$WORK/overlay.json"

    ( cd backend && heavy go test "$TEST_PKG" -run "$TEST_NAME" -count=1 -v -overlay="$WORK/overlay.json" ) > "$WORK/neg.log" 2>&1
    NEG_EXIT=$?
    # 只打印失败摘要：注入版本的 token 行会与主运行期望值冲突（同一 token 两个取值）。
    grep -E "^--- FAIL|^FAIL|^ *--- PASS" "$WORK/neg.log" | tail -5
    echo "NEG_INJECTION_EXIT=$NEG_EXIT"
    # 注入后用例必须转红：退出码非 0 且标签表不再全对。
    # 注意：注入只破坏 kind 优先级，故只取 LABEL_MISMATCH（PENDING_* 断言也会红但不参与判定）。
    NEG_MISMATCH="$(go_token LABEL_MISMATCH "$WORK/neg.log" 1)"
    NEG_OLD_MAP_RED=0
    if [ "$NEG_EXIT" -ne 0 ] && [ "$NEG_MISMATCH" -gt 0 ]; then
      NEG_OLD_MAP_RED=1
    fi
    echo "NEG_LABEL_MISMATCH=$NEG_MISMATCH"
    emit NEG_OLD_MAP_RED "$NEG_OLD_MAP_RED"
    ;;

  r2)
    VITEST_BIN="./node_modules/.bin/vitest"
    if [ ! -x "$REPO/frontend-mobile/$VITEST_BIN" ]; then
      # 本地 node_modules 缺失属基础设施缺失：显式判红并说明，不得 skip 过绿。
      echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found — run npm ci in frontend-mobile"
      emit RENDER_MERCHANT_OK 0
      emit RENDER_SITE_OK 0
      emit RENDER_NO_RAW_CODE 0
      emit VITEST_FAILED 1
      emit VITEST_EXIT 1
      verify_lib_finish "$ISSUE"
      exit $?
    fi

    TEST_FILE="scripts/page-smoke/join-invite-role-label-3061.test.jsx"
    (
      cd "$REPO/frontend-mobile" || exit 2
      export NVM_DIR="$HOME/.nvm"
      # shellcheck disable=SC1091
      [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1
      nvm use 22 >/dev/null 2>&1 || true
      heavy "$VITEST_BIN" run --config vitest.config.js "$TEST_FILE"
    ) > "$WORK/vitest.log" 2>&1
    VITEST_EXIT=$?

    strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(RENDER_|VITEST_)|Test Files|^ *Tests " "$WORK/vitest.clean.log" | tail -20

    VITEST_FAILED="$(strip_ansi "$WORK/vitest.log" | sed -nE 's/^[[:space:]]*Tests[[:space:]]+([0-9]+) failed.*/\1/p' | tail -1)"
    case "${VITEST_FAILED:-}" in ''|*[!0-9]*) VITEST_FAILED=0 ;; esac

    emit RENDER_MERCHANT_OK "$(vit_token RENDER_MERCHANT_OK "$WORK/vitest.clean.log" 0)"
    emit RENDER_SITE_OK "$(vit_token RENDER_SITE_OK "$WORK/vitest.clean.log" 0)"
    emit RENDER_NO_RAW_CODE "$(vit_token RENDER_NO_RAW_CODE "$WORK/vitest.clean.log" 0)"
    emit VITEST_FAILED "$VITEST_FAILED"
    emit VITEST_EXIT "$VITEST_EXIT"

    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---"
      strip_ansi "$WORK/vitest.log" | tail -40
    fi
    ;;

  r3)
    STAFF_INVITE="backend/handlers/staff_invite.go"
    JOIN_MODAL="frontend-mobile/src/components/JoinSiteModal.jsx"

    # 守卫 1：邀请标签中文码表恰好 1 个 owner（`"merchant_member":` 作为 map 键只在
    # 唯一出口文件出现；再抄一份 → 2）。
    LABEL_TABLE_OWNERS="$(grep -rlE '"merchant_member"[[:space:]]*:' backend --include='*.go' 2>/dev/null \
      | grep -v '_test\.go$' | wc -l | tr -d ' ')"
    echo "# 标签码表 owner 文件："
    grep -rlE '"merchant_member"[[:space:]]*:' backend --include='*.go' 2>/dev/null | grep -v '_test\.go$' || true

    # 守卫 2：`staff_invite.go` 不得残留局部 roleLabel 映射或「回显业务码」兜底。
    LOCAL_MAP_LITERAL="$(grep -cE '^[[:space:]]*roleLabel[[:space:]]*:=[[:space:]]*map\[string\]string' "$STAFF_INVITE" || true)"
    RAW_FALLBACK="$(grep -cE 'label = inv\.Role' "$STAFF_INVITE" || true)"
    LOCAL_ROLELABEL_MAP=$(( ${LOCAL_MAP_LITERAL:-0} + ${RAW_FALLBACK:-0} ))
    echo "# $STAFF_INVITE: roleLabel 局部映射=$LOCAL_MAP_LITERAL 英文码兜底=$RAW_FALLBACK"

    # 守卫 3：前端消费点不得自建「业务码 → 中文」映射（D1 单一 owner）。
    FRONTEND_INLINE_ROLEMAP="$(grep -cE "(merchant_member|merchant_staff|platform_staff|repair_technician|site_member|['\"]member['\"])" "$JOIN_MODAL" || true)"
    case "${FRONTEND_INLINE_ROLEMAP:-}" in ''|*[!0-9]*) FRONTEND_INLINE_ROLEMAP=0 ;; esac
    echo "# $JOIN_MODAL: 角色业务码出现次数=$FRONTEND_INLINE_ROLEMAP"

    GUARD_OK=0
    if [ "$LABEL_TABLE_OWNERS" = "1" ] && [ "$LOCAL_ROLELABEL_MAP" = "0" ] && [ "$FRONTEND_INLINE_ROLEMAP" = "0" ]; then
      GUARD_OK=1
    fi

    emit LABEL_TABLE_OWNERS "$LABEL_TABLE_OWNERS"
    emit LOCAL_ROLELABEL_MAP "$LOCAL_ROLELABEL_MAP"
    emit FRONTEND_INLINE_ROLEMAP "$FRONTEND_INLINE_ROLEMAP"
    emit GUARD_OK "$GUARD_OK"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
