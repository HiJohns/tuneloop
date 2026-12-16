#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2391.sh — 证据执行器（#2391 人员管理 IA 壳）
#
# 用法：bash scripts/verify-2391.sh <r1|r2|r3|r4|r5|r6|r7|selfcheck>   # 产物写到 stdout
#   bash scripts/verify-2391.sh r1 > docs/evidence/2391/R1-view-units.txt 2>&1
#
#   r1  纯函数单测 + 真实导出派生值（13 token）
#   r2  聚合口径（影子/师傅/可见性/展示字段）+ 翻转后的 #2386 用例（PG 定向 go test）
#   r3  红证据：回退 JOIN 角色过滤 → 同一用例必须判红（trap 还原）
#   r4  真实 DOM（esbuild + headless Chromium）：两 Tab / 默认直属 / 切 Tab scope=all / 创建按钮门控
#   r5  三份核心文档的静态断言（只证明「文档写了什么」）
#   r6  PC 构建（npm --prefix frontend-pc run build）
#   r7  改动文件 ESLint
#   selfcheck 只验证接线（provenance + 合同对账），不触发工具链、不写产物
#
# #3046：验收 token 的唯一来源是 plan 的 `## Evidence Contract`；本脚本
# `. scripts/verify-lib.sh`，产物首行 `verify_lib_provenance`、末行
# `verify_lib_finish`（自动对账整张合同）。
#
# 产物只由 stdout 写一次：调用方负责重定向。脚本内部**不再**二次打开同一路径。
#
# #2391 D11：重命令（go test / npm build）经 `$HOME/.config/opencode/scripts/heavy-run.sh`
# （host 锁），runner 自身不持锁；ESLint 与 node 单测/渲染不取锁。
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

ISSUE=2391
SCRATCH="$ROOT/tmp/verify-$ISSUE"
# 本机 /tmp 是受限 tmpfs：Go/浏览器临时目录一律放 home 侧缓存。
GO_TMP="$HOME/.cache/tuneloop-build-$ISSUE"
mkdir -p "$SCRATCH" "$GO_TMP" || exit 2
export TMPDIR="$GO_TMP"
export GOTMPDIR="$GO_TMP"

# handlers 包测试需要一次性 PG（与 #2386/#3265 同端口约定）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
HEAVY_LOCK_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|selfcheck) ;;
  *)
    echo "usage: bash scripts/verify-2391.sh r1|r2|r3|r4|r5|r6|r7|selfcheck" >&2
    exit 2
    ;;
esac

# provenance 先算到变量再输出（产物是 tracked 文件时，先截断再算会恒 dirty=true）。
PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

if [ "$MODE" = "selfcheck" ]; then
  printf '%s\n' "$PROV"
  echo "SELFCHECK: wiring ok (r1/r2/r3/r4/r5/r6/r7)"
  verify_lib_finish "$ISSUE"
  exit $?
fi

emit() { verify_lib_emit "$1"; }

# heavy CMD...：经 host 锁执行一条重命令（D11）。返回命令退出码；锁超时=75。
heavy() {
  if [ -x "$HEAVY" ]; then
    bash "$HEAVY" --timeout "$HEAVY_LOCK_TIMEOUT" -- "$@"
  else
    echo "WARN:HEAVY_RUN_MISSING (running locally)" >&2
    "$@"
  fi
}

# tok <log> <NAME> → 该 log 里最后一条 NAME=<整数> 的值，缺失输出 "-"
tok() {
  local v
  v="$(sed -n "s/.*[^A-Za-z0-9_]$2=\([0-9][0-9]*\)$/\1/p" "$1" 2>/dev/null | tail -1)"
  printf '%s\n' "${v:--}"
}

# ok_line <log> <name> → 1 表示 `--- PASS: <name>` 出现
ok_line() {
  if grep -qE "^--- PASS: $2 " "$1" 2>/dev/null; then printf '1\n'; else printf '0\n'; fi
}

# ---------------------------------------------------------------------------
# R1：纯函数单测 + 真实导出派生值
# ---------------------------------------------------------------------------
row_r1() {
  local log="$SCRATCH/r1-units.log"
  local rc rc2 fail tokens

  ( cd frontend-pc && node --test --test-reporter=tap src/utils/staffMembersView.test.js ) > "$log" 2>&1
  rc=$?
  fail="$(sed -n 's/^# fail \([0-9][0-9]*\)$/\1/p' "$log" | tail -1)"
  if [ -z "$fail" ]; then
    fail="$(grep -c '^not ok ' "$log" 2>/dev/null || true)"
  fi
  [ -n "$fail" ] || fail=1
  if [ "$rc" != "0" ] && [ "$fail" = "0" ]; then fail=1; fi

  cat > "$SCRATCH/r1-tokens.mjs" <<'EOF'
const mod = await import(process.env.VIEW_MODULE_URL)
const merchant = mod.resolveStaffScopePolicy('merchant_admin')
const site = mod.resolveStaffScopePolicy('site_admin')
const query = mod.buildStaffMembersQuery({ scope: 'all', identity: '', siteId: null, keyword: '  ', page: 1, pageSize: 20 })
const row = mod.toStaffMemberRow({
  user_id: 'u1',
  sites: [{ name: '东城网点' }, { name: '西城网点' }],
  identities: ['merchant_admin', 'site_admin', 'repair_technician'],
})
const values = {
  SCOPE_TABS_MERCHANT: merchant.tabs ? 1 : 0,
  SCOPE_DEFAULT_MERCHANT_DIRECT: merchant.defaultScope === 'direct' ? 1 : 0,
  SCOPE_TABS_SITE_ADMIN: site.tabs ? 1 : 0,
  SCOPE_DEFAULT_SITE_ADMIN_ALL: site.defaultScope === 'all' ? 1 : 0,
  SCOPE_ACTIVE_INVALID_FALLBACK:
    mod.resolveStaffScope('bogus', merchant) === 'direct' && mod.resolveStaffScope('direct', site) === 'all' ? 1 : 0,
  CREATE_MERCHANT_ALLOWED: mod.canCreateMemberOnStaffPage('merchant_admin') ? 1 : 0,
  CREATE_PLATFORM_ALLOWED: mod.canCreateMemberOnStaffPage('system_admin') ? 1 : 0,
  INVITE_MERCHANT_ALLOWED: mod.canManageInvitesOnStaffPage('merchant_admin') ? 1 : 0,
  INVITE_PLATFORM_ALLOWED: mod.canManageInvitesOnStaffPage('system_admin') ? 1 : 0,
  QUERY_OMITS_BLANK: Object.keys(query).sort().join(',') === 'page,page_size,scope' ? 1 : 0,
  QUERY_SCOPE_ALL: query.scope === 'all' ? 1 : 0,
  ROW_ID_IS_USER_ID: row && row.id === 'u1' ? 1 : 0,
  ROW_SITE_NAMES: row && row.site_name ? row.site_name.split('、').filter(Boolean).length : 0,
  ROW_IDENTITY_LABELS: row && row.identity_labels ? row.identity_labels.length : 0,
}
console.log(Object.entries(values).map(([k, v]) => `${k}=${v}`).join('\n'))
EOF
  tokens="$(VIEW_MODULE_URL="file://$ROOT/frontend-pc/src/utils/staffMembersView.js" node "$SCRATCH/r1-tokens.mjs" 2>"$SCRATCH/r1-tokens.err")"
  rc2=$?

  printf '%s\n' "$PROV"
  echo "# R1 纯函数：node --test frontend-pc/src/utils/staffMembersView.test.js（tap reporter）"
  echo "# 派生值由真实导出计算：resolveStaffScopePolicy / resolveStaffScope / canCreateMemberOnStaffPage / buildStaffMembersQuery / toStaffMemberRow"
  echo "# node-test rc=$rc tokens rc=$rc2"
  emit "UNITS_FAIL=$fail"
  if [ "$rc2" = "0" ] && [ -n "$tokens" ]; then
    while IFS= read -r entry; do
      [ -n "$entry" ] || continue
      emit "$entry"
    done <<< "$tokens"
  else
    echo "# token 计算失败：$(sed -n '1,3p' "$SCRATCH/r1-tokens.err")"
  fi

  verify_lib_finish "$ISSUE"
}

# 跑一个（或多个）handlers 用例；$1 = -run 正则，$2 = 日志路径
run_go_case() {
  local pattern="$1" log="$2"
  heavy bash -c "cd '$ROOT/backend' && exec go test ./handlers -run '$pattern' -v -count=1" > "$log" 2>&1
  return $?
}

R2_CASES='TestStaffMembers(Shadow2391|Aggregate_2386|Scope_2386|Platform_2386|DefaultScope_2386|IdentityRoles_2386|MerchantRole_2386|DirectIsolation_2386)'
LEGACY_CASES='TestStaffMembersAggregate_2386|TestStaffMembersScope_2386|TestStaffMembersPlatform_2386|TestStaffMembersDefaultScope_2386|TestStaffMembersIdentityRoles_2386|TestStaffMembersMerchantRole_2386|TestStaffMembersDirectIsolation_2386'

# ---------------------------------------------------------------------------
# R2：聚合口径（direct/all）+ 翻转后的 #2386 用例
# ---------------------------------------------------------------------------
row_r2() {
  local log="$SCRATCH/r2-go.log"
  local rc legacy=1 name
  run_go_case "$R2_CASES" "$log"
  rc=$?

  for name in ${LEGACY_CASES//|/ }; do
    if [ "$(ok_line "$log" "$name")" != "1" ]; then legacy=0; fi
  done

  printf '%s\n' "$PROV"
  echo "# R2 go test ./handlers -run '${R2_CASES}' -v（PG ${POSTGRES_HOST}:${POSTGRES_PORT}）"
  echo "# 用例：TestStaffMembersShadow2391（R2 正向）+ 7 个翻转后的 #2386 用例"
  echo "# 日志：${log#"$ROOT"/}"
  emit "GO_TEST_EXIT=$rc"
  emit "SHADOW_IN_DIRECT=$(tok "$log" SHADOW_IN_DIRECT)"
  emit "SHADOW_IN_ALL=$(tok "$log" SHADOW_IN_ALL)"
  emit "SHADOW_MERCHANT_ROLE_SET=$(tok "$log" SHADOW_MERCHANT_ROLE_SET)"
  emit "DIRECT_IN_DIRECT=$(tok "$log" DIRECT_IN_DIRECT)"
  emit "DIRECT_IN_ALL=$(tok "$log" DIRECT_IN_ALL)"
  emit "TECH_IN_DIRECT=$(tok "$log" TECH_IN_DIRECT)"
  emit "TECH_IN_ALL=$(tok "$log" TECH_IN_ALL)"
  emit "OBSOLETE_HIDDEN=$(tok "$log" OBSOLETE_HIDDEN)"
  emit "HAS_IAM_TRUE=$(tok "$log" HAS_IAM_TRUE)"
  emit "HAS_IAM_FALSE=$(tok "$log" HAS_IAM_FALSE)"
  emit "ATTRIBUTION_MISSING_FLAGGED=$(tok "$log" ATTRIBUTION_MISSING_FLAGGED)"
  emit "POSITION_PRESENT=$(tok "$log" POSITION_PRESENT)"
  emit "LEGACY_CASES_PASS=$legacy"

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R3：红证据——回退 JOIN 角色过滤后，同一用例必须判红
# ---------------------------------------------------------------------------
row_r3() {
  local f="backend/handlers/staff_members.go"
  local backup="$SCRATCH/r3-staff_members.go.bak"
  local log="$SCRATCH/r3-red.log"
  local rc red_scope restore

  [ -f "$f" ] || { echo "ERROR: missing $f" >&2; return 2; }
  grep -qF 'LOWER(mm.role) IN ?' "$f" || { echo "ERROR: RED_PATCH_ANCHOR_MISSING (D6.1 join)" >&2; return 2; }
  grep -qF 'LOWER(role) IN ?", directRoles' "$f" || { echo "ERROR: RED_PATCH_ANCHOR_MISSING (D6.1 directs)" >&2; return 2; }
  cp "$f" "$backup" || return 2
  restore() {
    cp "$backup" "$f"
    rm -f "$backup"
  }
  trap restore EXIT

  # 回退 D6.1：只去掉 mm JOIN 上的直属角色白名单（影子角色重新被当成直属）。
  # `directs` 查询仍保留白名单，因此 `directRoles` 仍有引用——既不会触发 Go unused
  # 编译失败，也不会引入悬空 `.Where(...)` 链式语法错误；红证据必须来自断言失败。
  sed -i \
    -e 's| AND LOWER(mm.role) IN ?"|"|' \
    -e 's|^\tjoinArgs := \[\]interface{}{directRoles}$|\tjoinArgs := []interface{}{}|' \
    "$f" || { echo "ERROR: RED_PATCH_APPLY_FAILED" >&2; return 2; }
  if grep -qF 'LOWER(mm.role) IN ?' "$f"; then
    echo "ERROR: RED_PATCH_NOT_APPLIED" >&2
    return 2
  fi

  run_go_case 'TestStaffMembersShadow2391' "$log"
  rc=$?

  restore
  trap - EXIT
  if git diff --quiet -- "$f"; then restore=1; else restore=0; fi

  red_scope="$(tok "$log" SHADOW_IN_DIRECT)"
  # 红证据必须来自「测试断言失败」，不能把编译失败当成红（fail-closed）。
  red_failed=0
  if [ "$rc" = "1" ] \
    && grep -qE '^--- FAIL: TestStaffMembersShadow2391 ' "$log" \
    && ! grep -qE '^FAIL[[:space:]]+tuneloop-backend/handlers \[build failed\]' "$log"; then
    red_failed=1
  fi

  printf '%s\n' "$PROV"
  echo "# R3 红证据：回退 D6.1 的 mm JOIN 角色白名单后跑同一用例"
  echo "# 预期：定向用例失败（--- FAIL: TestStaffMembersShadow2391）且日志出现 SHADOW_IN_DIRECT=1；还原后 git diff 为空"
  echo "# 日志：${log#"$ROOT"/}"
  emit "RED_EXIT=$red_failed"
  emit "RED_SHADOW_IN_DIRECT=$red_scope"
  emit "RESTORE_CLEAN=$restore"

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R4：真实 DOM（esbuild + headless Chromium）
# ---------------------------------------------------------------------------
row_r4() {
  local log="$SCRATCH/r4-dom.log"
  local rc
  node scripts/verify-2391.mjs > "$log" 2>&1
  rc=$?

  printf '%s\n' "$PROV"
  echo "# R4 真实 DOM：esbuild 打包真实 StaffManagement + 真实 services/api.js，headless Chromium 渲染三角色并点击 Tab"
  echo "# window.fetch 被替换为路由表；请求 URL 由真实 request() 序列化，故 scope 断言的是真实查询串"
  echo "# harness rc=$rc 日志：${log#"$ROOT"/}"
  grep -E '^# ' "$log" || true
  if [ "$rc" = "0" ]; then
    grep -E '^DOM_[A-Z_]+=[0-9]+$' "$log" | while IFS= read -r entry; do emit "$entry"; done
  else
    echo "# harness failed:"
    sed -n '1,5p' "$log"
  fi

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R5：核心文档静态断言
# ---------------------------------------------------------------------------
row_r5() {
  local ui="docs/spec/ui/ui.md" features="docs/spec/features.md" api="docs/spec/api/api.md"
  local tab default_direct platform_ro feat api_section
  tab="$(grep -cF '两 Tab（#2391）' "$ui" 2>/dev/null || true)"
  default_direct="$(grep -cF '「直属成员（默认）」' "$ui" 2>/dev/null || true)"
  platform_ro="$(grep -cF '平台管理员只读（#2391 D4）' "$ui" 2>/dev/null || true)"
  feat="$(grep -cF '直属成员（默认）' "$features" 2>/dev/null || true)"
  api_section="$(grep -c '^#### 10\.18\.9 成员聚合视图' "$api" 2>/dev/null || true)"

  printf '%s\n' "$PROV"
  echo "# R5 文档静态断言（只证明文档写了什么，不替代 R4）："
  echo "#   ui.md: 「两 Tab（#2391）」/「直属成员（默认）」/「平台管理员只读（#2391 D4）」"
  echo "#   features.md: 「直属成员（默认）」；api.md: §10.18.9 成员聚合视图"
  emit "DOC_UI_TAB=$( [ "${tab:-0}" -ge 1 ] && echo 1 || echo 0 )"
  emit "DOC_UI_DEFAULT_DIRECT=$( [ "${default_direct:-0}" -ge 1 ] && echo 1 || echo 0 )"
  emit "DOC_UI_PLATFORM_READONLY=$( [ "${platform_ro:-0}" -ge 1 ] && echo 1 || echo 0 )"
  emit "DOC_FEATURES_TAB=$( [ "${feat:-0}" -ge 1 ] && echo 1 || echo 0 )"
  emit "DOC_API_SECTION=$( [ "${api_section:-0}" -ge 1 ] && echo 1 || echo 0 )"

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R6：PC 构建
# ---------------------------------------------------------------------------
row_r6() {
  local log="$SCRATCH/r6-build.log"
  local rc index=0
  heavy bash -c "cd '$ROOT' && exec npm --prefix frontend-pc run build" > "$log" 2>&1
  rc=$?
  [ -f frontend-pc/dist/index.html ] && index=1

  printf '%s\n' "$PROV"
  echo "# R6 npm --prefix frontend-pc run build（经 heavy-run host 锁）"
  echo "# 日志：${log#"$ROOT"/}"
  emit "BUILD_RC=$rc"
  emit "BUILD_INDEX_HTML=$index"

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R7：改动文件 ESLint
# ---------------------------------------------------------------------------
row_r7() {
  local log="$SCRATCH/r7-eslint.log"
  local rc errors
  ( cd frontend-pc && npx eslint src/pages/StaffManagement.jsx src/services/api.js src/utils/staffMembersView.js ) > "$log" 2>&1
  rc=$?
  errors="$(sed -n 's/^✖ [0-9][0-9]* problems\? (\([0-9][0-9]*\) errors\?.*/\1/p' "$log" | tail -1)"
  [ -n "$errors" ] || errors=0
  if [ "$rc" != "0" ] && [ "$errors" = "0" ]; then errors=1; fi

  printf '%s\n' "$PROV"
  echo "# R7 npx eslint（三个改动源文件；前端 eslint 配置忽略 **/*.test.js）"
  echo "# 日志：${log#"$ROOT"/}（rc=$rc）"
  emit "ESLINT_EXIT=$rc"
  emit "ESLINT_ERRORS=$errors"

  verify_lib_finish "$ISSUE"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  r7) row_r7 ;;
esac
