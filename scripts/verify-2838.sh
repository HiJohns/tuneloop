#!/usr/bin/env bash
# scripts/verify-2838.sh — Evidence Contract executor for #2838.
#
# 用法：bash scripts/verify-2838.sh <r1|r2|r3>
#   r1 → 角色段映射 6 行 + 三元组（@testing-library render + DOM 断言）
#   r2 → 真实 Profile 渲染（H5 + weapp 同口径）+ member-only 负例 + ESLint no-undef
#   r3 → docs/spec/ui/ui.md §2.5a 口径（site_admin 隐含 site_member）
#
# 输出（stdout，首行 provenance；调用方按合同重定向到 docs/evidence/2838/<row>.txt）：
#   # build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false
#   KEY=value...
# 任一行断言不成立 → 非 0 退出。
set -uo pipefail

ROW="${1:-}"
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT" || exit 2

ISSUE=2838
TEST_FILE="scripts/page-smoke/profile-identity-badge-2838.test.jsx"
IDENTITY_UTIL="src/utils/identity.js"
UI_DOC="docs/spec/ui/ui.md"
HEAVY_RUN="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

usage() { echo "usage: $0 <r1|r2|r3>" >&2; exit 2; }
[ -n "$ROW" ] || usage

# Node 22（Taro v4 / vitest 兼容；AGENTS.md「Node.js 版本要求」）
NODE22="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | tail -1)"
if [ -z "$NODE22" ] && ! command -v node >/dev/null 2>&1; then
  echo "ERROR:node22-not-found" >&2
  exit 2
fi
[ -n "$NODE22" ] && export PATH="$NODE22:$PATH"

FIX_SHA="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
[ -n "$FIX_SHA" ] || FIX_SHA="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=8 "$FIX_SHA")"
DIRTY=false
if [ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp')" ]; then
  DIRTY=true
fi
printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$SHORT" "$FIX_SHA" "$DIRTY"

run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" -- "$@"
  else
    "$@"
  fi
}

# 干净 worktree 没有 node_modules（被 gitignore）：复用主工作树已安装的依赖。
ensure_frontend_deps() {
  [ -e "$REPO_ROOT/frontend-mobile/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$REPO_ROOT/frontend-mobile/node_modules" 2>/dev/null && return 0
  fi
  ( cd "$REPO_ROOT/frontend-mobile" && run_heavy npm ci --prefer-offline --no-audit --no-fund )
}

# kv <log> <KEY> — 从 vitest 日志取机器行；缺行返回 missing。
kv() {
  if grep -qE "(^|[[:space:]])$2=" "$1" 2>/dev/null; then
    grep -m1 -E "(^|[[:space:]])$2=" "$1" | sed -E "s/.*$2=//" | head -1
    return 0
  fi
  printf 'missing'
}

rc=0
check() { # <KEY> <expected> <actual>
  printf '%s=%s\n' "$1" "$3"
  [ "$3" = "$2" ] || rc=1
}

ensure_frontend_deps

case "$ROW" in
r1)
  log="$REPO_ROOT/tmp/verify-${ISSUE}-r1.log"
  (
    cd "$REPO_ROOT/frontend-mobile" || exit 2
    run_heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t 'TestIdentityRoleBadge2838' --reporter=verbose
  ) > "$log" 2>&1
  test_rc=$?
  printf 'TEST_EXIT=%d\n' "$test_rc"
  [ "$test_rc" = "0" ] || rc=1
  grep -qE "Tests[[:space:]]+[1-9][0-9]* passed" "$log" || rc=1

  check ROLE_ADMIN_MEMBER '管理员' "$(kv "$log" ROLE_ADMIN_MEMBER)"
  check ROLE_ADMIN '管理员' "$(kv "$log" ROLE_ADMIN)"
  check ROLE_MEMBER '员工' "$(kv "$log" ROLE_MEMBER)"
  check ROLE_ADMIN_TECH '管理员 · 维修师傅' "$(kv "$log" ROLE_ADMIN_TECH)"
  check ROLE_MEMBER_TECH '员工 · 维修师傅' "$(kv "$log" ROLE_MEMBER_TECH)"
  check ROLE_EMPTY '员工' "$(kv "$log" ROLE_EMPTY)"
  check ROLE_TRIPLE '管理员 · 维修师傅' "$(kv "$log" ROLE_TRIPLE)"
  check NO_ADMIN_MEMBER_PAIR '1' "$(kv "$log" NO_ADMIN_MEMBER_PAIR)"
  check NAIVE_OLD_IMPL_RED '1' "$(kv "$log" NAIVE_OLD_IMPL_RED)"

  # 红样锚点：修前（BASE_REF）的 identity.js 确实没有集合精简（只作对照，不复制旧实现）。
  BASE_REF="${BASE_REF:-$(git merge-base HEAD origin/develop 2>/dev/null || git rev-parse HEAD^)}"
  base_no_dedup=0
  if git show "${BASE_REF}:frontend-mobile/src/utils/identity.js" 2>/dev/null | grep -q 'site_member'; then
    base_src="$(git show "${BASE_REF}:frontend-mobile/src/utils/identity.js" 2>/dev/null || true)"
    if printf '%s' "$base_src" | grep -q "roles.includes('site_admin')"; then
      base_no_dedup=0
    else
      base_no_dedup=1
    fi
  fi
  check BASE_ROLE_FN_NO_DEDUP '1' "$base_no_dedup"
  printf 'VITEST_EXIT=%d\n' "$test_rc"
  ;;

r2)
  log="$REPO_ROOT/tmp/verify-${ISSUE}-r2.log"
  (
    cd "$REPO_ROOT/frontend-mobile" || exit 2
    run_heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t 'TestProfileBadgeAdminMember' --reporter=verbose
  ) > "$log" 2>&1
  test_rc=$?
  (
    cd "$REPO_ROOT/frontend-mobile" || exit 2
    run_heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t 'TestProfileBadgeMemberOnly2838' --reporter=verbose
  ) > "$log.member" 2>&1
  member_rc=$?
  printf 'TEST_EXIT=%d\nMEMBER_TEST_EXIT=%d\n' "$test_rc" "$member_rc"
  [ "$test_rc" = "0" ] || rc=1
  [ "$member_rc" = "0" ] || rc=1
  grep -qE "Tests[[:space:]]+[1-9][0-9]* passed" "$log" || rc=1
  grep -qE "Tests[[:space:]]+[1-9][0-9]* passed" "$log.member" || rc=1

  check BADGE_TEXT 'cadenza · 海淀店 · 管理员' "$(kv "$log" BADGE_TEXT)"
  check H5_BADGE_TEXT 'cadenza · 海淀店 · 管理员' "$(kv "$log" H5_BADGE_TEXT)"
  check PARITY '1' "$(kv "$log" PARITY)"
  check NO_UNDEFINED '1' "$(kv "$log" NO_UNDEFINED)"
  check NO_LEADING_SEP '1' "$(kv "$log" NO_LEADING_SEP)"
  check MEMBER_ONLY_BADGE_TEXT 'cadenza · 海淀店 · 员工' "$(kv "$log.member" MEMBER_ONLY_BADGE_TEXT)"
  check ADMIN_WORD_ABSENT_ON_MEMBER '1' "$(kv "$log.member" ADMIN_WORD_ABSENT_ON_MEMBER)"

  lint_log="$REPO_ROOT/tmp/verify-${ISSUE}-r2-eslint.log"
  (
    cd "$REPO_ROOT/frontend-mobile" || exit 2
    run_heavy npx eslint "$IDENTITY_UTIL" "$TEST_FILE"
  ) > "$lint_log" 2>&1
  lint_rc=$?
  no_undef="$(grep -cE 'no-undef' "$lint_log" 2>/dev/null || true)"
  no_undef="${no_undef:-0}"
  printf 'ESLINT_EXIT=%d\n' "$lint_rc"
  check ESLINT_NOUNDEF '0' "$no_undef"
  printf 'VITEST_EXIT=%d\n' $(( test_rc + member_rc ))
  [ $(( test_rc + member_rc )) = "0" ] || rc=1
  ;;

r3)
  admin_implies=0
  tech_parallel=0
  old_sentence=1
  grep -Fq '`site_admin` 隐含 `site_member`' "$UI_DOC" && admin_implies=1
  grep -Fq '其它角色（如维修师傅）仍并列' "$UI_DOC" && tech_parallel=1
  grep -Fq '（多角色以 ` · ` 连接）' "$UI_DOC" || old_sentence=0
  check UI_ADMIN_IMPLIES_MEMBER '1' "$admin_implies"
  check UI_TECH_STILL_PARALLEL '1' "$tech_parallel"
  check OLD_MULTI_ROLE_SENTENCE '0' "$old_sentence"
  [ "$admin_implies" = "1" ] && [ "$tech_parallel" = "1" ] && [ "$old_sentence" = "0" ] || rc=1
  printf 'DOCS_EXIT=%d\n' "$rc"
  ;;

*)
  usage
  ;;
esac

exit "$rc"
