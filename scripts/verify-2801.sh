#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2801.sh — 证据生成器（#2801 PC 成员 Modal 消费 deferred_roles）
#
# 口径（Accepted Plan）：
#   R1 提示判定纯函数（5 形态 + 损坏输入）              → verify-2801.sh r1（node --test）
#   R2 接线守卫（两组件 existing 分支 / 单源 / 不动新建） → r2（node --test 结构断言）
#   R3 端点响应复验（#2788 既有用例，不改后端）          → r3（go test，一次性 PG）
#   R4 ESLint + PC 构建                                 → r4
#   R5 ui.md 口径（承诺保留 + 路径边界 + 商户同规则）    → r5
#
# 产物首行 provenance `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `# RESULT=PASS|FAIL`。
# 重命令（node --test / go test / npm run build）一律经 heavy-run.sh 取 host 锁（AGENTS #2651）。
# 测试库 = 一次性 PostgreSQL 127.0.0.1:15433（不触达 dev/prod）；tmp/ 不作证据。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="6cef19f57343470b7b878e1e382218020458db0a"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="6cef19f57343470b7b878e1e382218020458db0a"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    echo "usage: $0 <r1..r5>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2801
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
UI_DOC="docs/spec/ui/ui.md"

# 前端/后端一次性测试库与构建环境。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TMPDIR="${TMPDIR:-$REPO/tmp/verify-$ISSUE-build}"
mkdir -p "$TMPDIR"

# Node 22（Taro/vite 与 node --test 的既有口径；缺失显式失败，不静默跳过）。
NODE_BIN="${NODE_BIN:-}"
if [ -z "$NODE_BIN" ]; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin; do
    [ -x "$cand/node" ] && NODE_BIN="$cand" && break
  done
fi
if [ -z "$NODE_BIN" ] || [ ! -x "$NODE_BIN/node" ]; then
  echo "RISK:no-node-v22 (set NODE_BIN to a Node 22 bin dir)" >&2
  exit 1
fi
export PATH="$NODE_BIN:$PATH"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_FIRST_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi
}

require_tokens() { # log tokens...
  local log="$1"; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$log" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    return 1
  fi
}

NAME=""
RC=0
LOG="$WORK/$MODE.log"
: > "$LOG"

case "$MODE" in
  r1)
    NAME="R1-notice-unit.txt"
    ( cd "$REPO/frontend-pc" && heavy node --test --test-reporter=tap tests/deferredRoles-2801.test.mjs ) \
      > "$WORK/raw.log" 2>&1
    RC_NODE=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# pendingActivationNotice：命中 / 字段缺失 / 空数组 / 与 role_errors 并存 / 损坏输入"
      printf 'NODE_TEST_EXIT=%s\n' "$RC_NODE"
      grep -oE '(NOTICE_TEXT_OK|NOTICE_ABSENT_EMPTY|NOTICE_EMPTY_ARR_EMPTY|NOTICE_WITH_ROLE_ERRORS|NOTICE_GARBAGE_EMPTY)=1' "$WORK/raw.log" | sort -u
      if [ "$RC_NODE" = "0" ]; then echo "R1_OK"; else echo "R1_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R1_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'NODE_TEST_EXIT=0' 'NOTICE_TEXT_OK=1' 'NOTICE_ABSENT_EMPTY=1' \
      'NOTICE_EMPTY_ARR_EMPTY=1' 'NOTICE_WITH_ROLE_ERRORS=1' 'NOTICE_GARBAGE_EMPTY=1' || RC=1
    ;;
  r2)
    NAME="R2-wiring.txt"
    ( cd "$REPO/frontend-pc" && heavy node --test --test-reporter=tap tests/deferredRolesWiring-2801.test.mjs ) \
      > "$WORK/raw.log" 2>&1
    RC_NODE=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# 两组件 existing 分支消费顺延提示；组件内无 deferred_roles 字面量；新建用户分支不动；role_errors 仍 warning"
      printf 'NODE_TEST_EXIT=%s\n' "$RC_NODE"
      grep -oE '(SITE_EXISTING_CONSUMES|MERCHANT_EXISTING_CONSUMES|CALLSITE_COUNT_SITE|CALLSITE_COUNT_MERCHANT|NEW_USERS_BRANCH_UNTOUCHED|ROLE_ERRORS_WARNING_KEPT)=1' "$WORK/raw.log" | sort -u
      grep -oE 'DEFERRED_LITERAL_OUTSIDE_UTIL=[0-9]+' "$WORK/raw.log" | sort -u
      if [ "$RC_NODE" = "0" ]; then echo "R2_OK"; else echo "R2_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R2_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'NODE_TEST_EXIT=0' 'SITE_EXISTING_CONSUMES=1' 'MERCHANT_EXISTING_CONSUMES=1' \
      'CALLSITE_COUNT_SITE=1' 'CALLSITE_COUNT_MERCHANT=1' 'DEFERRED_LITERAL_OUTSIDE_UTIL=0' \
      'NEW_USERS_BRANCH_UNTOUCHED=1' 'ROLE_ERRORS_WARNING_KEPT=1' || RC=1
    ;;
  r3)
    NAME="R3-endpoint.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers \
        -run 'TestAddMember2788_(ExistingPendingUser|LegacyInvite)DefersRoles' -count=1 -v -timeout 20m ) \
      > "$WORK/raw.log" 2>&1
    RC_GO=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# 端点复验（#2788 既有用例，不改后端）：pending 账号 user_ids 绑定 → deferred_roles，不写 role_errors"
      printf 'GO_TEST_EXIT=%s\n' "$RC_GO"
      grep -oE 'CASE_(A|B)_[A-Z_]+=[A-Za-z0-9_]+' "$WORK/raw.log" | sort -u
      if [ "$RC_GO" = "0" ]; then echo "R3_OK"; else echo "R3_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R3_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'CASE_B_DEFERRED=1' 'CASE_B_ASSIGN=0' \
      'CASE_B_REASON=pending_activation' 'CASE_B_ROLE_ERRORS=0' 'CASE_B_LOCAL_STATUS=pending' \
      'CASE_A_DEFERRED=1' || RC=1
    ;;
  r4)
    NAME="R4-build.txt"
    ( cd "$REPO/frontend-pc" && npx eslint \
        src/utils/deferredRoles.js \
        src/components/SiteMemberManagement.jsx \
        src/components/MerchantMemberManagement.jsx ) > "$WORK/r4.lint.log" 2>&1
    RC_LINT=$?
    NO_UNDEF="$(grep -c 'no-undef' "$WORK/r4.lint.log" || true)"
    ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$WORK/r4.build.log" 2>&1
    RC_BUILD=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# ESLint（3 个前端文件）+ vite 生产构建"
      printf 'ESLINT_EXIT=%s\n' "$RC_LINT"
      printf 'NO_UNDEF=%s\n' "$NO_UNDEF"
      printf 'PC_BUILD_EXIT=%s\n' "$RC_BUILD"
      tail -3 "$WORK/r4.build.log"
      if [ "$RC_LINT" = "0" ] && [ "$NO_UNDEF" = "0" ] && [ "$RC_BUILD" = "0" ]; then echo "R4_OK"; else echo "R4_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R4_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'ESLINT_EXIT=0' 'NO_UNDEF=0' 'PC_BUILD_EXIT=0' || RC=1
    ;;
  r5)
    NAME="R5-docs.txt"
    KEPT=0
    grep -Fq '仅提示「已添加，激活后自动分配权限」' "$REPO/$UI_DOC" && KEPT=1
    PENDING_PATH=0
    grep -Fq '只可能出现在「绑定既有 pending 账号」路径' "$REPO/$UI_DOC" && PENDING_PATH=1
    MERCHANT_RULE=0
    if grep -Fq 'MerchantMemberManagement.jsx' "$REPO/$UI_DOC" \
      && grep -Fq '商户成员管理' "$REPO/$UI_DOC"; then
      MERCHANT_RULE=1
    fi
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      printf 'FIX_REF=%s\n' "$FIX_SHA"
      echo "# ui.md：承诺原文保留 + pending 路径边界 + 商户成员同规则"
      printf 'UI_DEFERRED_NOTICE_KEPT=%s\n' "$KEPT"
      printf 'UI_PENDING_PATH_CLARIFIED=%s\n' "$PENDING_PATH"
      printf 'UI_MERCHANT_SAME_RULE=%s\n' "$MERCHANT_RULE"
      if [ "$KEPT" = "1" ] && [ "$PENDING_PATH" = "1" ] && [ "$MERCHANT_RULE" = "1" ]; then
        echo "DOCS_EXIT=0"
        echo "R5_OK"
      else
        echo "DOCS_EXIT=1"
        echo "R5_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R5_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'DOCS_EXIT=0' 'UI_DEFERRED_NOTICE_KEPT=1' 'UI_PENDING_PATH_CLARIFIED=1' \
      'UI_MERCHANT_SAME_RULE=1' || RC=1
    ;;
esac

if [ "$RC" = "0" ]; then
  echo "# RESULT=PASS" >> "$LOG"
else
  echo "# RESULT=FAIL" >> "$LOG"
fi

ART="$OUT_DIR/$NAME"
cp "$LOG" "$ART"
echo "ARTIFACT=$ART"
if [ "$RC" != "0" ]; then
  echo "RESULT: FAIL ($MODE)" >&2
  exit 1
fi
echo "RESULT: PASS ($MODE)"
