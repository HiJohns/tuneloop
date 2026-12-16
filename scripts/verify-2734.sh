#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2734.sh — 证据生成器（#2734 商户名锚链解析 + 身份徽标商户段）
#
# 行定义（Accepted Plan #2734 / Decision Lock D1–D9）：
#   r1  锚链解析 + /users/me 输出（含修前红样）      → docs/evidence/2734/R1-users-me-tenant-name.txt
#   r2  同文件调用点统一 + 既有解析器委托           → docs/evidence/2734/R2-resolver-callers.txt
#   r3  徽标双端一致与回退（既有 #2502 渲染用例）    → docs/evidence/2734/R3-profile-render.txt
#   r4  文档口径（锚链/歧义/空串/顾客不返回）        → docs/evidence/2734/R4-docs.txt
#
# 用法：bash scripts/verify-2734.sh <r1|r2|r3|r4>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="d8f043d05998c1fd7c2760b4b552b61b2faa8b64"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2734
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="/usr/local/go/bin:$HOME/go/bin:$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

# 测试库按 Issue 隔离（TestMain 用 TUNELOOP_TEST_DB，名称须匹配 tuneloop_test*）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2734}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-2734}"
export GOCACHE="${GOCACHE:-$HOME/.cache/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"

# node v22（前端渲染用例）
NODE22_BIN=""
for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
  [ -x "$cand/node" ] && NODE22_BIN="$cand" && break
done

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
BASE_REF="${BASE_REF:-$(git merge-base origin/develop HEAD 2>/dev/null || true)}"
if [ -z "$BASE_REF" ]; then
  echo "INFRA-BLOCKED: BASE_REF not resolvable" >&2
  exit 2
fi
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

USER_STAFF="backend/handlers/user_staff.go"
RESOLVER="backend/handlers/merchant_name_resolve.go"
INVITE="backend/handlers/staff_invite.go"
BADGE_TEST="scripts/page-smoke/profile-identity-badge-2502.test.jsx"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --timeout 3600 -- "$@"; else "$@"; fi
}

ensure_frontend_deps() {
  [ -e "$REPO/frontend-mobile/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$REPO/frontend-mobile/node_modules" 2>/dev/null && return 0
  fi
  ( cd "$REPO/frontend-mobile" && heavy npm ci --prefer-offline --no-audit --no-fund )
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

RC=0
LOG="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
trap 'rm -f "$LOG"' EXIT
: > "$LOG"

finish() {
  local name=$1
  local art="$OUT_DIR/$name"
  { printf '%s\n%s\n' "$PROV" "# tree=$HEAD_SHA base=$BASE_REF generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

case "$MODE" in
r1)
  ( cd backend && heavy go build ./... ) > "$LOG" 2>&1
  build_rc=$?
  echo "GO_BUILD=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || RC=1

  ( cd backend && heavy go test ./handlers -run 'TestGetCurrentUser2734' -count=1 -v ) >> "$LOG" 2>&1
  test_rc=$?
  echo "HANDLER_TEST_EXIT=$test_rc" >> "$LOG"
  [ "$test_rc" = "0" ] || RC=1

  # 修前红样：基线只有单键 merchants.tenant_id 查询，且无 org 锚 / 无解析器。
  BASE_USER_STAFF="$LOG.base-user-staff.go"
  git show "$BASE_REF:$USER_STAFF" > "$BASE_USER_STAFF" 2>/dev/null
  if grep -Fq 'Table("merchants").Select("name").Where("tenant_id = ?", tenantForMerchant)' "$BASE_USER_STAFF"; then
    echo "BASE_TENANT_ONLY_LOOKUP=1" >> "$LOG"
  else
    echo "BASE_TENANT_ONLY_LOOKUP=0" >> "$LOG"; RC=1
  fi
  if grep -Fq 'resolveMerchantNameByScope' "$BASE_USER_STAFF"; then
    echo "BASE_NO_ORG_ANCHOR=0" >> "$LOG"; RC=1
  else
    echo "BASE_NO_ORG_ANCHOR=1" >> "$LOG"
  fi
  if grep -Fq 'org_id = ?' "$RESOLVER" && grep -Fq 'resolveMerchantNameByScope' "$USER_STAFF"; then
    echo "HEAD_HAS_ORG_ANCHOR=1" >> "$LOG"
  else
    echo "HEAD_HAS_ORG_ANCHOR=0" >> "$LOG"; RC=1
  fi

  rm -f "$BASE_USER_STAFF"
  require_tokens "$LOG" "GO_BUILD=0" "HANDLER_TEST_EXIT=0" "ORG_ANCHOR_NAME=cadenza" \
    "SELF_REGISTERED_STAFF_NAME=cadenza" "SHARED_TENANT_AMBIGUOUS_EMPTY=1" "CUSTOMER_KEY_ABSENT=1" \
    "EARLY_RETURN_NAME=cadenza" "BASE_TENANT_ONLY_LOOKUP=1" "BASE_NO_ORG_ANCHOR=1" "HEAD_HAS_ORG_ANCHOR=1"
  finish "R1-users-me-tenant-name.txt"
  ;;
r2)
  ( cd backend && heavy go test ./handlers -run 'TestCheckUserExists2734|TestResolveMerchantNameForSite2734|TestListMyPendingInvitations' -count=1 -v ) > "$LOG" 2>&1
  test_rc=$?
  echo "HANDLER_TEST_EXIT=$test_rc" >> "$LOG"
  [ "$test_rc" = "0" ] || RC=1

  # 唯一解析实现：1 个 resolveMerchantNameByScope、1 个 uniqueMerchantName 查询点，
  # user_staff.go 不再直写 merchants 查询，staff_invite.go 已委托（无本地 models.Merchant 查询）。
  RESOLVER_FUNCS="$(grep -rhc 'func resolveMerchantNameByScope(' backend/handlers/*.go | awk '{n+=$1} END{print n+0}')"
  UNIQUE_FUNCS="$(grep -rhc 'func uniqueMerchantName(' backend/handlers/*.go | awk '{n+=$1} END{print n+0}')"
  USER_STAFF_TABLE="$(grep -c 'Table("merchants")' "$USER_STAFF" || true)"
  USER_STAFF_NAMESEL="$(grep -c 'Select("name")' "$USER_STAFF" || true)"
  INVITE_NAMESEL="$(grep -c 'Select("name")' "$INVITE" || true)"
  echo "RESOLVER_IMPL_COUNT=${RESOLVER_FUNCS:-0}" >> "$LOG"
  echo "UNIQUE_QUERY_COUNT=${UNIQUE_FUNCS:-0}" >> "$LOG"
  echo "USER_STAFF_TABLE_COUNT=${USER_STAFF_TABLE:-0}" >> "$LOG"
  echo "USER_STAFF_NAME_SELECT_COUNT=${USER_STAFF_NAMESEL:-0}" >> "$LOG"
  echo "INVITE_NAME_SELECT_COUNT=${INVITE_NAMESEL:-0}" >> "$LOG"
  if [ "${RESOLVER_FUNCS:-0}" = "1" ] && [ "${UNIQUE_FUNCS:-0}" = "1" ] \
     && [ "${USER_STAFF_TABLE:-0}" = "0" ] && [ "${USER_STAFF_NAMESEL:-0}" = "0" ] \
     && [ "${INVITE_NAMESEL:-0}" = "0" ]; then
    echo "SINGLE_RESOLVER_IMPL=1" >> "$LOG"
  else
    echo "SINGLE_RESOLVER_IMPL=0" >> "$LOG"; RC=1
  fi

  require_tokens "$LOG" "HANDLER_TEST_EXIT=0" "CHECK_USER_MERCHANT_NAME=cadenza" \
    "INVITE_MERCHANT_NAME=示例商户铭牌" "SINGLE_RESOLVER_IMPL=1"
  finish "R2-resolver-callers.txt"
  ;;
r3)
  if [ -z "$NODE22_BIN" ]; then
    echo "RISK:no-node-v22" >> "$LOG"; RC=1; finish "R3-profile-render.txt"
  fi
  export PATH="$NODE22_BIN:$PATH"
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R3-profile-render.txt"; }
  ( cd frontend-mobile && heavy npx vitest run --config vitest.config.js "$BADGE_TEST" --reporter=verbose ) >> "$LOG" 2>&1
  vitest_rc=$?
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1
  require_tokens "$LOG" "VITEST_EXIT=0" "BADGE_TEXT=cadenza · 卡丹萨乐器 · 管理员" \
    "H5_BADGE_TEXT=cadenza · 卡丹萨乐器 · 管理员" "PARITY=1" "NO_UNDEFINED=1" "NO_LEADING_SEP=1" \
    "CUSTOMER_BADGE_ABSENT=1"
  finish "R3-profile-render.txt"
  ;;
r4)
  # 只截取 §2.4.1 与 §2.5a 的相关段落，避免整份文档当证据。
  API_FILE="$LOG.api"; UI_FILE="$LOG.ui"
  sed -n '/#### 2.4.1/,/^### 2.5 /p' docs/spec/api/api.md > "$API_FILE"
  sed -n '/#### 头部身份徽标/,/#### 顾客视图/p' docs/spec/ui/ui.md > "$UI_FILE"
  { echo "=== api.md §2.4.1 (anchored tenant_name row) ==="; grep -n 'tenant_name' "$API_FILE"
    echo "=== ui.md §2.5a (badge data source) ==="; cat "$UI_FILE"; } > "$LOG"
  RC=0
  if grep -Fq 'merchants.org_id' "$API_FILE" && grep -Fq 'merchants.tenant_id' "$API_FILE" \
     && grep -Fq '组织锚链' "$API_FILE"; then
    echo "API_ANCHOR_CHAIN=1" >> "$LOG"
  else
    echo "API_ANCHOR_CHAIN=0" >> "$LOG"; RC=1
  fi
  if grep -Fq '歧义' "$API_FILE" && grep -Fq '取不到时为 `""`' "$API_FILE"; then
    echo "API_AMBIGUOUS_EMPTY=1" >> "$LOG"
  else
    echo "API_AMBIGUOUS_EMPTY=0" >> "$LOG"; RC=1
  fi
  if grep -Fq '顾客上下文不返回' "$API_FILE"; then
    echo "API_CUSTOMER_ABSENT=1" >> "$LOG"
  else
    echo "API_CUSTOMER_ABSENT=0" >> "$LOG"; RC=1
  fi
  if grep -Fq '组织锚链' "$UI_FILE" && grep -Fq 'api.md' "$UI_FILE"; then
    echo "UI_DATASOURCE_SYNC=1" >> "$LOG"
  else
    echo "UI_DATASOURCE_SYNC=0" >> "$LOG"; RC=1
  fi
  # 负例：文档不得残留「只按 JWT tid 解析 merchants.name」的旧口径。
  if grep -Eq '按 JWT `tid` 解析 `merchants\.name`' "$API_FILE"; then
    echo "STALE_TID_ONLY_CLAIM=1" >> "$LOG"; RC=1
  else
    echo "STALE_TID_ONLY_CLAIM=0" >> "$LOG"
  fi
  if grep -Fq 'JWT `tid` → `merchants.name`' "$UI_FILE"; then
    echo "STALE_UI_TID_ONLY_CLAIM=1" >> "$LOG"; RC=1
  else
    echo "STALE_UI_TID_ONLY_CLAIM=0" >> "$LOG"
  fi
  rm -f "$API_FILE" "$UI_FILE"
  echo "DOCS_EXIT=$RC" >> "$LOG"
  require_tokens "$LOG" "DOCS_EXIT=0" "API_ANCHOR_CHAIN=1" "API_AMBIGUOUS_EMPTY=1" \
    "API_CUSTOMER_ABSENT=1" "UI_DATASOURCE_SYNC=1" "STALE_TID_ONLY_CLAIM=0"
  finish "R4-docs.txt"
  ;;
esac
