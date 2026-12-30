#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2393.sh — 证据执行器（#2393 成员详情承载维修师档案）
#
# 用法：bash scripts/verify-2393.sh <r1|r2|r3|r4|r5|r6|r7|r8|selfcheck>   # 产物写到 stdout
#   bash scripts/verify-2393.sh r1 > docs/evidence/2393/R1-api-user-filter.txt 2>&1
#
#   r1  GET /api/technician-profiles?user_id= 过滤（go build ./... + 定向 go test）
#   r2  technicianProfileForm.js 纯函数单测 + 真实导出 token
#   r3  成员详情抽屉真实 DOM（esbuild + headless Chromium + window.fetch 路由表）
#   r4  App 菜单与 /technician-profiles 路由下线真实 DOM
#   r5  五份核心文档静态断言
#   r6  PC 构建（npm --prefix frontend-pc run build）
#   r7  改动前端文件 ESLint
#   r8  既有前端测试语义翻转回归（node --test 两个测试文件）
#   selfcheck 只验证接线（provenance + 合同对账），不触发工具链
#
# #3046：验收 token 的唯一来源是 plan 的 `## Evidence Contract`；本脚本
# `. scripts/verify-lib.sh`，产物首行 `verify_lib_provenance`、末行
# `verify_lib_finish`（自动对账整张合同）。
#
# 产物只由 stdout 写一次：调用方负责重定向。脚本内部**不再**二次打开同一路径。
#
# #2393 D11：重命令（go build/test、npm build）经 `$HOME/.config/opencode/scripts/heavy-run.sh`。
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

ISSUE=2393
SCRATCH="$ROOT/tmp/verify-$ISSUE"
GO_TMP="$HOME/.cache/tuneloop-build-$ISSUE"
mkdir -p "$SCRATCH" "$GO_TMP" || exit 2
export TMPDIR="$GO_TMP"
export GOTMPDIR="$GO_TMP"

# handlers 包测试需要一次性 PG（与 #2391/#3809 同端口约定）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

HEAVY="$HOME/.config/opencode/scripts/heavy-run.sh"
HEAVY_LOCK_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|selfcheck) ;;
  *)
    echo "usage: bash scripts/verify-2393.sh r1|r2|r3|r4|r5|r6|r7|r8|selfcheck" >&2
    exit 2
    ;;
esac

# provenance 先算到变量再输出（重生成已提交产物时，证据目录不计入 dirty）。
verify_lib_dirty() {
  local repo out
  repo="$(verify_lib_repo_root)"
  out="$(git -C "$repo" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

if [ "$MODE" = "selfcheck" ]; then
  printf '%s\n' "$PROV"
  echo "SELFCHECK: wiring ok (r1/r2/r3/r4/r5/r6/r7/r8)"
  verify_lib_finish "$ISSUE"
  exit $?
fi

emit() { verify_lib_emit "$1"; }

heavy() {
  if [ -x "$HEAVY" ]; then
    bash "$HEAVY" --timeout "$HEAVY_LOCK_TIMEOUT" -- "$@"
  else
    echo "WARN:HEAVY_RUN_MISSING (running locally)" >&2
    "$@"
  fi
}

tok() {
  local v
  v="$(sed -n "s/.*[^A-Za-z0-9_]$2=\([0-9][0-9]*\)$/\1/p" "$1" 2>/dev/null | tail -1)"
  printf '%s\n' "${v:--}"
}

# ---------------------------------------------------------------------------
# R1：GET /api/technician-profiles?user_id= 过滤
# ---------------------------------------------------------------------------
row_r1() {
  local build_log="$SCRATCH/r1-build.log" test_log="$SCRATCH/r1-test.log"
  local build_rc test_rc
  heavy bash -c "cd '$ROOT/backend' && exec go build ./..." > "$build_log" 2>&1
  build_rc=$?
  heavy bash -c "cd '$ROOT/backend' && exec go test ./handlers -run '^TestTechnicianProfileFilter2393$' -v -count=1" > "$test_log" 2>&1
  test_rc=$?

  printf '%s\n' "$PROV"
  echo "# R1 go build ./... + go test ./handlers -run '^TestTechnicianProfileFilter2393$' -v（PG ${POSTGRES_HOST}:${POSTGRES_PORT}）"
  echo "# 日志：${build_log#"$ROOT"/} / ${test_log#"$ROOT"/}"
  emit "GO_BUILD_EXIT=$build_rc"
  emit "GO_TEST_EXIT=$test_rc"
  emit "FILTER_MATCHES_OWNER=$(tok "$test_log" FILTER_MATCHES_OWNER)"
  emit "FILTER_EMPTY_WHEN_NONE=$(tok "$test_log" FILTER_EMPTY_WHEN_NONE)"
  emit "FILTER_ISOLATES_TENANT=$(tok "$test_log" FILTER_ISOLATES_TENANT)"
  emit "FILTER_INVALID_USER_ID_400=$(tok "$test_log" FILTER_INVALID_USER_ID_400)"

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R2：纯函数单测 + 真实导出 token
# ---------------------------------------------------------------------------
row_r2() {
  local log="$SCRATCH/r2-units.log"
  local rc fail tokens rc2
  ( cd frontend-pc && node --test --test-reporter=tap src/utils/technicianProfileForm.test.js ) > "$log" 2>&1
  rc=$?
  fail="$(sed -n 's/^# fail \([0-9][0-9]*\)$/\1/p' "$log" | tail -1)"
  if [ -z "$fail" ]; then
    fail="$(grep -c '^not ok ' "$log" 2>/dev/null || true)"
  fi
  [ -n "$fail" ] || fail=1
  if [ "$rc" != "0" ] && [ "$fail" = "0" ]; then fail=1; fi

  cat > "$SCRATCH/r2-tokens.mjs" <<'TOKENS'
const mod = await import(process.env.FORM_MODULE_URL)
const parseArray = mod.parseExperience('[{"craft":"钢琴","years":12},{"craft":"小提琴","years":8}]')
const payload = mod.buildExperiencePayload([
  { craft: '', years: 1 },
  { craft: '钢琴', years: '12' },
  { craft: '   ', years: 2 },
])
const picked = mod.pickTechnicianProfile([{ id: 'p1', user_id: 'u1' }, { id: 'p2', user_id: 'u2' }], 'u2')
const missing = mod.pickTechnicianProfile([{ id: 'p1', user_id: 'u1' }], 'u9')
const values = {
  PARSE_ARRAY_LEN: Array.isArray(parseArray) ? parseArray.length : 0,
  PARSE_BAD_JSON_EMPTY: mod.parseExperience('{bad json').length === 0 ? 1 : 0,
  BUILD_EXPERIENCE_FILTERS_BLANK: (payload.length === 1 && payload[0].craft === '钢琴' && payload[0].years === 12) ? 1 : 0,
  PICK_PROFILE_BY_USER: picked && picked.id === 'p2' ? 1 : 0,
  PICK_PROFILE_MISSING: missing === null ? 1 : 0,
  VIEW_MERCHANT_ALLOWED: mod.canViewTechnicianProfileOnStaffPage('merchant_admin') ? 1 : 0,
  VIEW_PLATFORM_ALLOWED: (mod.canViewTechnicianProfileOnStaffPage('system_admin') && mod.canViewTechnicianProfileOnStaffPage('platform_staff')) ? 1 : 0,
  VIEW_SITE_DENIED: (!mod.canViewTechnicianProfileOnStaffPage('site_admin') && !mod.canViewTechnicianProfileOnStaffPage('site_member')) ? 1 : 0,
  EDIT_MERCHANT_ALLOWED: mod.canEditTechnicianProfileOnStaffPage('merchant_admin', 'active', 'active') ? 1 : 0,
  EDIT_SITE_DENIED: !mod.canEditTechnicianProfileOnStaffPage('site_admin', 'active', 'active') ? 1 : 0,
  EDIT_INACTIVE_MEMBER_DENIED: !mod.canEditTechnicianProfileOnStaffPage('merchant_admin', 'inactive', 'active') ? 1 : 0,
}
console.log(Object.entries(values).map(([k, v]) => `${k}=${v}`).join('\n'))
TOKENS
  tokens="$(FORM_MODULE_URL="file://$ROOT/frontend-pc/src/utils/technicianProfileForm.js" node "$SCRATCH/r2-tokens.mjs" 2>"$SCRATCH/r2-tokens.err")"
  rc2=$?

  printf '%s\n' "$PROV"
  echo "# R2 纯函数：node --test frontend-pc/src/utils/technicianProfileForm.test.js（tap reporter）"
  echo "# 派生值由真实导出计算：parseExperience / buildExperiencePayload / pickTechnicianProfile / canView / canEdit"
  echo "# node-test rc=$rc tokens rc=$rc2"
  emit "UNITS_FAIL=$fail"
  if [ "$rc2" = "0" ] && [ -n "$tokens" ]; then
    while IFS= read -r entry; do
      [ -n "$entry" ] || continue
      emit "$entry"
    done <<< "$tokens"
  else
    echo "# token 计算失败：$(sed -n '1,3p' "$SCRATCH/r2-tokens.err")"
  fi

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R3：成员详情抽屉真实 DOM
# ---------------------------------------------------------------------------
row_r3() {
  local log="$SCRATCH/r3-dom.log" rc
  node scripts/verify-2393.mjs r3 > "$log" 2>&1
  rc=$?

  printf '%s\n' "$PROV"
  echo "# R3 真实 DOM：esbuild 打包真实 StaffManagement/MemberDetailDrawer/TechnicianProfileFields + 真实 services/api.js"
  echo "# window.fetch 替换为路由表；PUT/POST/FormData 断言来自真实 request() 调用"
  echo "# harness rc=$rc 日志：${log#"$ROOT"/}"
  grep -E '^# ' "$log" || true
  grep -E '^DOM_[A-Z0-9_]+=[0-9]+$' "$log" || true
  if [ "$rc" != "0" ]; then
    echo "# harness failed:"
    sed -n '1,8p' "$log"
  fi

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R4：独立入口下线（App 菜单 + /technician-profiles 404）
# ---------------------------------------------------------------------------
row_r4() {
  local log="$SCRATCH/r4-dom.log" rc page_absent
  node scripts/verify-2393.mjs r4 > "$log" 2>&1
  rc=$?
  if [ -f frontend-pc/src/pages/System/TechnicianProfiles.jsx ]; then page_absent=0; else page_absent=1; fi

  printf '%s\n' "$PROV"
  echo "# R4 真实 DOM：esbuild 打包真实 App（BrowserRouter），http server 下分别渲染 /staff 与 /technician-profiles"
  echo "# harness rc=$rc 日志：${log#"$ROOT"/}"
  grep -E '^# ' "$log" || true
  grep -E '^DOM_[A-Z0-9_]+=[0-9]+$' "$log" || true
  emit "TECH_PROFILES_PAGE_FILE_ABSENT=$page_absent"
  if [ "$rc" != "0" ]; then
    echo "# harness failed:"
    sed -n '1,8p' "$log"
  fi

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R5：核心文档静态断言
# ---------------------------------------------------------------------------
row_r5() {
  local ui="docs/spec/ui/ui.md" features="docs/spec/features.md" api="docs/spec/api/api.md" cases="docs/cases/user-management.md" permissions="docs/spec/permissions.md"
  local ui_detail=0 entry_removed=0 section_always=0 feat_detail=0 cases_detail=0 api_filter=0
  local perm_entry_removed=0 ui_rt_simple=0 ui_no_redirect=0

  grep -qF '行点击打开成员详情抽屉' "$ui" && ui_detail=1
  if grep -qF '独立页/菜单/路由已下线' "$ui" && ! grep -qF '平台管理 → 维修师档案' "$ui"; then entry_removed=1; fi
  if grep -qF '档案段落始终显示' "$ui" && grep -qF '维修师档案（仅与维修师相关）' "$ui"; then section_always=1; fi
  if grep -qF '成员详情抽屉' "$features" && grep -qF '维修师档案' "$features"; then feat_detail=1; fi
  if grep -qF '历史档案（如 linghuqi）按 `user_id` 展示' "$cases" && grep -qF '停用不删档案' "$cases"; then cases_detail=1; fi
  if grep -qF '列表过滤（#2393）' "$api" && grep -qF '`user_id`' "$api" && grep -qF '400 / 40002' "$api"; then api_filter=1; fi
  if ! grep -qF '| 组织管理 | 维修师档案 | /technician-profiles |' "$permissions" \
    && ! grep -qF '同时承载维修师档案菜单/路由' "$permissions" \
    && grep -qF '独立菜单/路由已下线，档案随 `/staff` 成员详情承载' "$permissions"; then perm_entry_removed=1; fi
  if grep -qF '`StaffManagement.jsx` / `TechnicianProfileFields.jsx` 的 `bio` 简介' "$ui" \
    && ! grep -qF '`StaffManagement.jsx` / `TechnicianProfiles.jsx` 的 `bio` 简介' "$ui"; then ui_rt_simple=1; fi
  if grep -qF '`/technician-profiles` 直接 404（不重定向，#2393）' "$ui" \
    && ! grep -qF '`/technician-profiles` 的重定向落点即本页' "$ui"; then ui_no_redirect=1; fi

  printf '%s\n' "$PROV"
  echo "# R5 文档静态断言（只证明文档写了什么，不替代 R3/R4）："
  echo "#   ui.md: 行点击打开成员详情抽屉 / 独立页·菜单·路由已下线且旧菜单描述已移除 / 档案段落始终显示 / §3.34 新组件 / §3.28.1 直接 404 不重定向"
  echo "#   features.md: 成员详情抽屉 + 维修师档案；user-management.md: linghuqi 历史档案 + 停用不删档案；api.md: user_id 过滤"
  echo "#   permissions.md: 旧菜单/路由行移除 + member:invite 口径更新为档案端点/成员详情承载"
  emit "DOC_UI_DETAIL=$ui_detail"
  emit "DOC_UI_ENTRY_REMOVED=$entry_removed"
  emit "DOC_UI_SECTION_ALWAYS=$section_always"
  emit "DOC_FEATURES_DETAIL=$feat_detail"
  emit "DOC_CASES_DETAIL=$cases_detail"
  emit "DOC_API_USER_FILTER=$api_filter"
  emit "DOC_PERMISSIONS_ENTRY_REMOVED=$perm_entry_removed"
  emit "DOC_UI_RICHTEXT_SIMPLE_EDITORS=$ui_rt_simple"
  emit "DOC_UI_NO_TECH_REDIRECT=$ui_no_redirect"

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R6：PC 构建
# ---------------------------------------------------------------------------
row_r6() {
  local log="$SCRATCH/r6-build.log" rc index=0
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
  local log="$SCRATCH/r7-eslint.log" rc errors
  ( cd frontend-pc && npx eslint \
    src/components/MemberDetailDrawer.jsx \
    src/components/TechnicianProfileFields.jsx \
    src/pages/StaffManagement.jsx \
    src/components/CreateTechnicianModal.jsx \
    src/App.jsx \
    src/utils/technicianProfileForm.js \
    src/config/menuPermissions.js ) > "$log" 2>&1
  rc=$?
  errors="$(sed -n 's/^✖ [0-9][0-9]* problems\? (\([0-9][0-9]*\) errors\?.*/\1/p' "$log" | tail -1)"
  [ -n "$errors" ] || errors=0
  if [ "$rc" != "0" ] && [ "$errors" = "0" ]; then errors=1; fi

  printf '%s\n' "$PROV"
  echo "# R7 npx eslint（七个改动前端源文件）"
  echo "# 日志：${log#"$ROOT"/}（rc=$rc）"
  emit "ESLINT_EXIT=$rc"
  emit "ESLINT_ERRORS=$errors"

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R8：既有前端测试语义翻转回归
# ---------------------------------------------------------------------------
row_r8() {
  local access_log="$SCRATCH/r8-access.log" rich_log="$SCRATCH/r8-richtext.log"
  local access_rc rich_rc

  ( cd frontend-pc && node --test --test-reporter=tap tests/technicianProfilesAccess-3123.test.mjs ) > "$access_log" 2>&1
  access_rc=$?
  ( cd frontend-pc && node --test --test-reporter=tap tests/richTextEditorSingleSource-3733.test.mjs ) > "$rich_log" 2>&1
  rich_rc=$?

  printf '%s\n' "$PROV"
  echo "# R8 既有前端测试语义翻转：node --test tests/technicianProfilesAccess-3123.test.mjs + tests/richTextEditorSingleSource-3733.test.mjs"
  echo "# 日志：${access_log#"$ROOT"/} / ${rich_log#"$ROOT"/}"
  emit "ACCESS_TEST_RC=$access_rc"
  emit "RICH_TEXT_TEST_RC=$rich_rc"
  emit "TECH_PROFILES_PERMISSION_CONST_ABSENT=$(tok "$access_log" TECH_PROFILES_PERMISSION_CONST_ABSENT)"
  emit "TECH_PROFILES_MENU_ABSENT=$(tok "$access_log" TECH_PROFILES_MENU_ABSENT)"
  emit "TECH_PROFILES_ROUTE_ABSENT=$(tok "$access_log" TECH_PROFILES_ROUTE_ABSENT)"
  emit "STAFF_ROUTE_KEPT=$(tok "$access_log" STAFF_ROUTE_KEPT)"
  emit "T3733_SIMPLE_EDITORS_AUDITED=$(tok "$rich_log" T3733_SIMPLE_EDITORS_AUDITED)"
  emit "T3733_NO_THIRD_COPY=$(tok "$rich_log" T3733_NO_THIRD_COPY)"
  if [ "$access_rc" != "0" ]; then
    echo "# access test failed:"
    sed -n '1,12p' "$access_log"
  fi
  if [ "$rich_rc" != "0" ]; then
    echo "# rich text test failed:"
    sed -n '1,12p' "$rich_log"
  fi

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
  r8) row_r8 ;;
esac
