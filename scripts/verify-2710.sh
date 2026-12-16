#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2710.sh — 证据生成器（#2710 批量改价/批量设价入口按角色隐藏）
#
# 行定义（Accepted Plan #2710 / Decision Lock D1–D8）：
#   r1  业务角色门控判据（表驱动 + 朴素实现对照） → docs/evidence/2710/R1-role-gate.txt
#   r2  两页接线（列表页移除入口 + 工具条门控 + 库存页角色判据） → docs/evidence/2710/R2-frontend-wiring.txt
#   r3  服务端门控未放宽（双层防护，零后端 diff）  → docs/evidence/2710/R3-backend-gate.txt
#   r4  契约文档口径同步                           → docs/evidence/2710/R4-docs.txt
#
# 用法：bash scripts/verify-2710.sh <r1..r4>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="455d20b3b528fa5f7f3924255ee3731c51f76ea1"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1..r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2710
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="$HOME/go/bin:/usr/local/go/bin:$PATH"
# 构建缓存放 HOME（仓内 tmp/ 可能落在 tmpfs，链接期会触发配额）。
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-2710}"
export GOTMPDIR="${GOTMPDIR:-$HOME/.cache/gobuild-2710}"
export GOCACHE="${GOCACHE:-$HOME/.cache/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

WORK="$(mktemp -d "$HOME/.cache/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --timeout 3600 -- "$@"; else "$@"; fi
}

# ensure_frontend_deps：干净 worktree 里没有 node_modules（被 gitignore）。
# 优先复用主工作树（git-common-dir 的父目录）已安装的依赖，否则退回 npm ci。
ensure_frontend_deps() {
  [ -d "$REPO/frontend-pc/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-pc/node_modules" ]; then
    ln -s "$main/frontend-pc/node_modules" "$REPO/frontend-pc/node_modules" 2>/dev/null && return 0
  fi
  ( cd "$REPO/frontend-pc" && heavy npm ci --prefer-offline --no-audit --no-fund )
}

NAME=""; RC=0
LOG="$WORK/$MODE.log"; : > "$LOG"
ART="$OUT_DIR"

finish() {
  local name=$1
  local art="$ART/$name"
  { printf '%s\n%s\n' "$PROV" "# generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ) HEAD=$HEAD_SHA"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then echo "RESULT: FAIL ($MODE)" >&2; exit 1; fi
  echo "RESULT: PASS ($MODE)"
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

# ---------------------------------------------------------------- r1 角色判据
# 纯函数运行时探针：逐条打印 token（artifact 内机器可判定）。
node_probe_r1() {
  ( cd "$REPO/frontend-pc" && node --input-type=module -e '
import {
  BATCH_PRICING_ROLES,
  canBatchPriceRole,
} from "./src/utils/businessRole.js";

const flag = (c) => (c ? 1 : 0);

// 朴素实现 = 修复前「全员可见」（列表页零门控 / 库存页按 cusPerm，员工同样可见）。
const naive = () => true;

const visible = ["merchant_admin", "site_admin"];
const hidden = ["site_member", "repair_technician", "customer", "platform_staff", "system_admin"];
const malformed = ["", "   ", null, undefined, "unknown_role", "root", 0, {}, []];

console.log("ROLE_WHITELIST=" + [...BATCH_PRICING_ROLES].sort().join(","));
console.log("OK_SITE_MEMBER_HIDDEN=" + flag(canBatchPriceRole("site_member") === false));
console.log("OK_SITE_ADMIN_VISIBLE=" + flag(canBatchPriceRole("site_admin") === true));
console.log("OK_MERCHANT_ADMIN_VISIBLE=" + flag(canBatchPriceRole("merchant_admin") === true));
console.log("OK_SYSTEM_ADMIN_HIDDEN=" + flag(canBatchPriceRole("system_admin") === false));
console.log("OK_REPAIR_TECH_HIDDEN=" + flag(canBatchPriceRole("repair_technician") === false));
console.log("OK_CUSTOMER_HIDDEN=" + flag(canBatchPriceRole("customer") === false));
console.log("OK_PLATFORM_STAFF_HIDDEN=" + flag(canBatchPriceRole("platform_staff") === false));
console.log("OK_UNKNOWN_HIDDEN=" + flag(
  malformed.every((role) => canBatchPriceRole(role) === false)
));
console.log("OK_CASE_INSENSITIVE=" + flag(
  canBatchPriceRole("MERCHANT_ADMIN") === true &&
  canBatchPriceRole("  site_admin  ") === true &&
  canBatchPriceRole("Site_Member") === false
));
// 朴素实现（全员可见）必须与真实实现可区分：至少一个非白名单角色结论不同。
console.log("NAIVE_LEAK=" + flag(
  visible.concat(hidden).some((role) => naive(role) !== canBatchPriceRole(role))
));
' 2>&1 )
}

case "$MODE" in
r1)
  NAME="R1-role-gate.txt"
  ( cd "$REPO/frontend-pc" && node --test --test-reporter=tap tests/batchPricingEntryGate.test.mjs ) > "$WORK/node.log" 2>&1
  T=$?
  PASS_N="$(sed -n 's/^# pass \([0-9][0-9]*\)$/\1/p' "$WORK/node.log" | tail -1)"
  FAIL_N="$(sed -n 's/^# fail \([0-9][0-9]*\)$/\1/p' "$WORK/node.log" | tail -1)"
  echo "NODE_TEST_EXIT=$T" >> "$LOG"
  echo "TESTS_PASS=${PASS_N:-0}" >> "$LOG"
  echo "TESTS_FAIL=${FAIL_N:-missing}" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  [ "${FAIL_N:-1}" = "0" ] || RC=1
  [ "${PASS_N:-0}" -ge 6 ] && echo "TESTS_PASS_MIN=6" >> "$LOG" || { echo "TESTS_PASS_MIN=0" >> "$LOG"; RC=1; }

  PROBE="$(node_probe_r1)"
  printf '%s\n' "$PROBE" | grep -E '^[A-Z_]+=' >> "$LOG"
  printf '%s\n' "$PROBE" | grep -q '^OK_SITE_MEMBER_HIDDEN=1$' || RC=1

  require_tokens "$LOG" \
    'NODE_TEST_EXIT=0' 'TESTS_PASS_MIN=6' \
    'ROLE_WHITELIST=merchant_admin,site_admin' \
    'OK_SITE_MEMBER_HIDDEN=1' 'OK_SITE_ADMIN_VISIBLE=1' 'OK_MERCHANT_ADMIN_VISIBLE=1' \
    'OK_SYSTEM_ADMIN_HIDDEN=1' 'OK_REPAIR_TECH_HIDDEN=1' 'OK_CUSTOMER_HIDDEN=1' \
    'OK_PLATFORM_STAFF_HIDDEN=1' 'OK_UNKNOWN_HIDDEN=1' 'OK_CASE_INSENSITIVE=1' 'NAIVE_LEAK=1'
  ;;

r2)
  NAME="R2-frontend-wiring.txt"
  ensure_frontend_deps || echo "WARN:frontend-deps-missing" >> "$LOG"
  LIST="$REPO/frontend-pc/src/pages/admin/instrument/List.jsx"
  STOCK="$REPO/frontend-pc/src/pages/InstrumentStock.jsx"
  UTIL="$REPO/frontend-pc/src/utils/businessRole.js"

  # 列表页：批量定价 UI 与相关 import 必须清零（D1 选项 A）。
  LIST_BATCH_PRICE_UI="$( { grep -c '批量改价' "$LIST" || true; grep -c '批量修改价格' "$LIST" || true; } | paste -sd+ - | bc)"
  LIST_PRICE_IMPORT="$(grep -cE 'pricingApi|BatchPricingFields|buildBatchPricingPayload|emptyBatchPricingValues|BATCH_PRICE_FIELDS|batchPricingFeedback' "$LIST" || true)"

  # 列表页工具条：上架/下架 → instrument:update（一层），批量删除 → instrument:delete。
  TOOLBAR="$(awk '/Batch Operations Toolbar/,/取消选择/' "$LIST")"
  LIST_TOOLBAR_UPDATE_GATE="$(printf '%s\n' "$TOOLBAR" | grep -c '<PermissionGate code="instrument:update"' || true)"
  LIST_TOOLBAR_DELETE_GATE="$(printf '%s\n' "$TOOLBAR" | grep -c '<PermissionGate code="instrument:delete"' || true)"
  LIST_TOOLBAR_UP="$(printf '%s\n' "$TOOLBAR" | grep -c '批量上架' || true)"
  LIST_TOOLBAR_DOWN="$(printf '%s\n' "$TOOLBAR" | grep -c '批量下架' || true)"
  LIST_TOOLBAR_DEL="$(printf '%s\n' "$TOOLBAR" | grep -c '批量删除' || true)"

  # 库存页：批量设价走业务角色判据（canBatchPriceRole），且该按钮不再被
  # PermissionGate（cusPerm）包裹——门控维度错了正是本单根因。
  STOCK_USES_ROLE_PREDICATE="$(grep -c 'canBatchPriceRole(' "$STOCK" || true)"
  GUARD_NO="$(grep -n "canBatchPriceRole(businessRole) && view === 'stock'" "$STOCK" | head -1 | cut -d: -f1)"
  BTN_NO="$(grep -n '>批量设价（' "$STOCK" | head -1 | cut -d: -f1)"
  PERM_BETWEEN=missing
  if [ -n "$GUARD_NO" ] && [ -n "$BTN_NO" ] && [ "$GUARD_NO" -lt "$BTN_NO" ]; then
    PERM_BETWEEN="$(sed -n "${GUARD_NO},${BTN_NO}p" "$STOCK" | grep -c 'PermissionGate' || true)"
  fi
  STOCK_PRICE_BLOCK_UNGUARDED_BY_PERM=0
  [ "${PERM_BETWEEN:-missing}" = "0" ] && STOCK_PRICE_BLOCK_UNGUARDED_BY_PERM=1
  UTIL_HAS_PREDICATE=0; grep -q 'export function canBatchPriceRole' "$UTIL" && UTIL_HAS_PREDICATE=1

  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$WORK/build.log" 2>&1; PC_BUILD_EXIT=$?
  ( cd "$REPO/frontend-pc" && heavy npx eslint \
      src/utils/businessRole.js \
      src/pages/InstrumentStock.jsx \
      src/pages/admin/instrument/List.jsx \
      tests/batchPricingEntryGate.test.mjs ) > "$WORK/eslint.log" 2>&1; LINT_EXIT=$?
  LINT_NO_UNDEF="$(grep -c 'no-undef' "$WORK/eslint.log" || true)"

  {
    echo "LIST_BATCH_PRICE_UI=$LIST_BATCH_PRICE_UI"
    echo "LIST_PRICE_IMPORT=$LIST_PRICE_IMPORT"
    echo "LIST_TOOLBAR_UPDATE_GATE=$LIST_TOOLBAR_UPDATE_GATE"
    echo "LIST_TOOLBAR_DELETE_GATE=$LIST_TOOLBAR_DELETE_GATE"
    echo "LIST_TOOLBAR_UP=$LIST_TOOLBAR_UP"
    echo "LIST_TOOLBAR_DOWN=$LIST_TOOLBAR_DOWN"
    echo "LIST_TOOLBAR_DEL=$LIST_TOOLBAR_DEL"
    echo "STOCK_USES_ROLE_PREDICATE=$STOCK_USES_ROLE_PREDICATE"
    echo "STOCK_GUARD_LINE=$GUARD_NO"
    echo "STOCK_BUTTON_LINE=$BTN_NO"
    echo "STOCK_PERM_GATES_BETWEEN=$PERM_BETWEEN"
    echo "STOCK_PRICE_BLOCK_UNGUARDED_BY_PERM=$STOCK_PRICE_BLOCK_UNGUARDED_BY_PERM"
    echo "UTIL_HAS_PREDICATE=$UTIL_HAS_PREDICATE"
    echo "PC_BUILD_EXIT=$PC_BUILD_EXIT"
    echo "LINT_EXIT=$LINT_EXIT"
    echo "LINT_NO_UNDEF=$LINT_NO_UNDEF"
    echo "--- toolbar block ---"
    printf '%s\n' "$TOOLBAR"
    echo "--- stock price gate ---"
    [ -n "$GUARD_NO" ] && sed -n "${GUARD_NO},${BTN_NO}p" "$STOCK"
    echo "--- build tail ---"
    tail -5 "$WORK/build.log"
    echo "--- eslint tail ---"
    tail -10 "$WORK/eslint.log"
  } >> "$LOG"

  [ "$LIST_BATCH_PRICE_UI" = "0" ] || RC=1
  [ "$LIST_PRICE_IMPORT" = "0" ] || RC=1
  [ "$LIST_TOOLBAR_UPDATE_GATE" = "1" ] || RC=1
  [ "$LIST_TOOLBAR_DELETE_GATE" = "1" ] || RC=1
  [ "$LIST_TOOLBAR_UP" -ge 1 ] || RC=1
  [ "$LIST_TOOLBAR_DOWN" -ge 1 ] || RC=1
  [ "$LIST_TOOLBAR_DEL" -ge 1 ] || RC=1
  [ "$STOCK_USES_ROLE_PREDICATE" -ge 1 ] || RC=1
  [ "$STOCK_PRICE_BLOCK_UNGUARDED_BY_PERM" = "1" ] || RC=1
  [ "$UTIL_HAS_PREDICATE" = "1" ] || RC=1
  [ "$PC_BUILD_EXIT" = "0" ] || RC=1
  [ "$LINT_EXIT" = "0" ] || RC=1
  [ "$LINT_NO_UNDEF" = "0" ] || RC=1

  require_tokens "$LOG" \
    'LIST_BATCH_PRICE_UI=0' 'LIST_PRICE_IMPORT=0' 'LIST_TOOLBAR_UPDATE_GATE=1' \
    'LIST_TOOLBAR_DELETE_GATE=1' 'STOCK_USES_ROLE_PREDICATE=1' \
    'STOCK_PRICE_BLOCK_UNGUARDED_BY_PERM=1' 'PC_BUILD_EXIT=0' 'LINT_EXIT=0' 'LINT_NO_UNDEF=0'
  ;;

r3)
  NAME="R3-backend-gate.txt"
  MAIN="$REPO/backend/main.go"
  PRICING_LINE="$(grep -n '"/instruments/batch-pricing"' "$MAIN" | head -1)"
  STATUS_LINE="$(grep -n '"/instruments/batch/status"' "$MAIN" | head -1)"
  DELETE_LINE="$(grep -n '"/instruments/batch"' "$MAIN" | head -1)"

  BACKEND_ROUTE_PRESENT=0; [ -n "$PRICING_LINE" ] && BACKEND_ROUTE_PRESENT=1
  BACKEND_GATE_UNCHANGED=0
  printf '%s' "$PRICING_LINE" | grep -q 'middleware.RequireRole("ADMIN", "OWNER", "site_admin")' && \
    printf '%s' "$PRICING_LINE" | grep -q 'middleware.ExplicitTenantScope()' && BACKEND_GATE_UNCHANGED=1
  BACKEND_STATUS_GATE_UNCHANGED=0
  printf '%s' "$STATUS_LINE" | grep -q 'middleware.RequireCusPerm("instrument:update")' && BACKEND_STATUS_GATE_UNCHANGED=1
  BACKEND_DELETE_GATE_UNCHANGED=0
  printf '%s' "$DELETE_LINE" | grep -q 'middleware.RequireCusPerm("instrument:delete")' && BACKEND_DELETE_GATE_UNCHANGED=1
  # 本单不碰后端：① 相对 merge-base（本分支基线）零 diff；② fix commit 自身零 backend 文件。
  # 直接对比 `origin/develop` 会被集成分支后续合入的他人提交污染（非本单改动）。
  MERGE_BASE="$(git merge-base HEAD origin/develop 2>/dev/null || echo HEAD)"
  BACKEND_DIFF="$(git diff --name-only "$MERGE_BASE" HEAD -- backend 2>/dev/null | wc -l | tr -d ' ')"
  BACKEND_DIFF_EMPTY=0; [ "$BACKEND_DIFF" = "0" ] && BACKEND_DIFF_EMPTY=1
  BACKEND_FIX_COMMIT_DIFF="$(git diff --name-only "${FIX_SHA}^" "$FIX_SHA" -- backend 2>/dev/null | wc -l | tr -d ' ')"
  BACKEND_FIX_COMMIT_EMPTY=0; [ "$BACKEND_FIX_COMMIT_DIFF" = "0" ] && BACKEND_FIX_COMMIT_EMPTY=1

  {
    echo "BACKEND_ROUTE_PRESENT=$BACKEND_ROUTE_PRESENT"
    echo "BACKEND_GATE_UNCHANGED=$BACKEND_GATE_UNCHANGED"
    echo "BACKEND_STATUS_GATE_UNCHANGED=$BACKEND_STATUS_GATE_UNCHANGED"
    echo "BACKEND_DELETE_GATE_UNCHANGED=$BACKEND_DELETE_GATE_UNCHANGED"
    echo "BACKEND_MERGE_BASE=$MERGE_BASE"
    echo "BACKEND_DIFF=$BACKEND_DIFF"
    echo "BACKEND_DIFF_EMPTY=$BACKEND_DIFF_EMPTY"
    echo "BACKEND_FIX_COMMIT_DIFF=$BACKEND_FIX_COMMIT_DIFF"
    echo "BACKEND_FIX_COMMIT_EMPTY=$BACKEND_FIX_COMMIT_EMPTY"
    echo "ROUTE_PRICING=$PRICING_LINE"
    echo "ROUTE_STATUS=$STATUS_LINE"
    echo "ROUTE_DELETE=$DELETE_LINE"
  } >> "$LOG"

  [ "$BACKEND_ROUTE_PRESENT" = "1" ] || RC=1
  [ "$BACKEND_GATE_UNCHANGED" = "1" ] || RC=1
  [ "$BACKEND_STATUS_GATE_UNCHANGED" = "1" ] || RC=1
  [ "$BACKEND_DELETE_GATE_UNCHANGED" = "1" ] || RC=1
  [ "$BACKEND_DIFF_EMPTY" = "1" ] || RC=1
  [ "$BACKEND_FIX_COMMIT_EMPTY" = "1" ] || RC=1

  require_tokens "$LOG" \
    'BACKEND_ROUTE_PRESENT=1' 'BACKEND_GATE_UNCHANGED=1' 'BACKEND_STATUS_GATE_UNCHANGED=1' \
    'BACKEND_DELETE_GATE_UNCHANGED=1' 'BACKEND_DIFF_EMPTY=1' 'BACKEND_FIX_COMMIT_EMPTY=1'
  ;;

r4)
  NAME="R4-docs.txt"
  UI_DOC="$REPO/docs/spec/ui/ui.md"
  CASES_DOC="$REPO/docs/cases/instrument.md"
  STOCK="$REPO/frontend-pc/src/pages/InstrumentStock.jsx"

  # 乐器列表工具栏：必须显式声明「不含价格操作」，且旧的 `导出/设价` 措辞清零。
  UI_LIST_TOOLBAR_NO_PRICE=0
  if grep -Fq '乐器档案新增/编辑/导入/导出/排序；**不含任何价格操作**' "$UI_DOC" && \
     [ "$(grep -Fc '乐器档案新增/编辑/导入/导出/设价' "$UI_DOC" || true)" = "0" ]; then
    UI_LIST_TOOLBAR_NO_PRICE=1
  fi
  LIST_LINE="$(grep -F '乐器档案新增/编辑/导入/导出/排序' "$UI_DOC" | head -1)"
  # 库存监控写业务角色白名单。
  UI_STOCK_PRICE_GATE_ROLE=0
  grep -Fq '批量设价：业务角色 `merchant_admin` / `site_admin` 可见' "$UI_DOC" && UI_STOCK_PRICE_GATE_ROLE=1
  # namespace_admin（system_admin）不参与租户内定价的说明。
  UI_NAMESPACE_ADMIN_NOTE=0
  grep -Fq '`namespace_admin`（`system_admin`）**不参与**租户内定价' "$UI_DOC" && UI_NAMESPACE_ADMIN_NOTE=1
  # cases：乐器列表工具栏不含批量设价，且价格行改为「仅库存监控 + 角色白名单」。
  CASES_LIST_TOOLBAR_NO_PRICE=0
  CASES_LINE="$(grep -F '「乐器列表」工具栏：' "$CASES_DOC" | head -1)"
  if [ -n "$CASES_LINE" ] && printf '%s' "$CASES_LINE" | grep -Fq '无批量设价'; then CASES_LIST_TOOLBAR_NO_PRICE=1; fi
  CASES_PRICE_ROW_UPDATED=0
  grep -Fq '批量设价（仅库存监控 `/site/stock`）' "$CASES_DOC" && CASES_PRICE_ROW_UPDATED=1
  # 残留「只靠服务端兜底」旧口径（文档 + 源码）必须清零。
  STALE_SERVER_ONLY_NOTE="$( { grep -Fc '服务端 RequireRole 兜底' "$UI_DOC" || true; \
                              grep -Fc '服务端 RequireRole 兜底' "$STOCK" || true; } | paste -sd+ - | bc)"

  {
    echo "UI_LIST_TOOLBAR_NO_PRICE=$UI_LIST_TOOLBAR_NO_PRICE"
    echo "UI_STOCK_PRICE_GATE_ROLE=$UI_STOCK_PRICE_GATE_ROLE"
    echo "UI_NAMESPACE_ADMIN_NOTE=$UI_NAMESPACE_ADMIN_NOTE"
    echo "CASES_LIST_TOOLBAR_NO_PRICE=$CASES_LIST_TOOLBAR_NO_PRICE"
    echo "CASES_PRICE_ROW_UPDATED=$CASES_PRICE_ROW_UPDATED"
    echo "STALE_SERVER_ONLY_NOTE=$STALE_SERVER_ONLY_NOTE"
    echo "--- ui list toolbar line ---"
    printf '%s\n' "$LIST_LINE"
    echo "--- cases list toolbar line ---"
    printf '%s\n' "$CASES_LINE"
  } >> "$LOG"

  [ "$UI_LIST_TOOLBAR_NO_PRICE" = "1" ] || RC=1
  [ "$UI_STOCK_PRICE_GATE_ROLE" = "1" ] || RC=1
  [ "$UI_NAMESPACE_ADMIN_NOTE" = "1" ] || RC=1
  [ "$CASES_LIST_TOOLBAR_NO_PRICE" = "1" ] || RC=1
  [ "$CASES_PRICE_ROW_UPDATED" = "1" ] || RC=1
  [ "$STALE_SERVER_ONLY_NOTE" = "0" ] || RC=1

  require_tokens "$LOG" \
    'UI_LIST_TOOLBAR_NO_PRICE=1' 'UI_STOCK_PRICE_GATE_ROLE=1' 'UI_NAMESPACE_ADMIN_NOTE=1' \
    'CASES_LIST_TOOLBAR_NO_PRICE=1' 'CASES_PRICE_ROW_UPDATED=1' 'STALE_SERVER_ONLY_NOTE=0'
  ;;
esac

finish "$NAME"
