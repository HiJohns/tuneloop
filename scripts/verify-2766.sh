#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2766.sh — Evidence Contract 执行器（#2766）。
#
# 用法：bash scripts/verify-2766.sh [--issue N] <r1|r2|r3|r4|r5|r6> [<row> ...]
#
#   --issue N  证据归属 Issue（默认 2766）。同时决定 EDIR / provenance commit /
#              GOCACHE+TMPDIR 目录，使产物落到 docs/evidence/<N>/ 且 commit 指向
#              该单的 `fix(issue-<N>)` 提交（P12/P14 口径）。
#   多行       依次执行，逐行打印 `<row>: PASS|FAIL`；任一行失败 → 整体 exit 1。
#
#   r1 → docs/evidence/<N>/R1-redgreen.txt       （守卫红绿：修复前 500+孤儿 → 修复后 403 不建账号）
#   r2 → docs/evidence/<N>/R2-scope-matrix.txt   （角色 × 类型 × 范围矩阵 5 例 + 绑定失败文案 1 例）
#   r3 → docs/evidence/<N>/R3-frontend-pure.txt  （创建类型派生 + payload 组装的 node --test）
#   r4 → docs/evidence/<N>/R4-wiring-static.txt  （页面接线静态结构断言 + ESLint）
#   r5 → docs/evidence/<N>/R5-docs.txt           （api.md / ui.md 口径 token）
#   r6 → docs/evidence/<N>/R6-build.txt          （go build / 编译冒烟 / gofmt / PC 构建）
#
# 每份产物首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# 并在末尾追加可 grep 的 TOKEN=VALUE 断言行。
#
# 环境（可用环境变量覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_local
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="c9a99dfb5e8d53c3eb0bb57ebe943ae54907ab1a"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2766
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --issue) ISSUE="${2:-}"; shift 2 ;;
    --issue=*) ISSUE="${1#*=}"; shift ;;
    -h|--help) sed -n '2,26p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-6]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: $0 [--issue N] <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
      exit 2 ;;
  esac
done
[[ "$ISSUE" =~ ^[0-9]+$ ]] || { echo "ERROR: --issue must be numeric" >&2; exit 2; }
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 [--issue N] <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$ISSUE"
# Provenance 锚定到本单 fix commit（与 pre-ready P12/P14 同口径）。
resolve_pinned_commit() { # <pin> <issue> <default_issue>
  local pin="$1" issue="$2" default_issue="$3" json commit
  if [ "$issue" = "$default_issue" ]; then
    printf '%s\n' "$pin"
    return 0
  fi
  json="docs/evidence/$issue/evidence.json"
  commit="$(sed -n 's/^[[:space:]]*"commit":[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1/p' "$json" 2>/dev/null | head -1)"
  if [ -z "$commit" ]; then
    echo "ERROR: issue $issue has no pinned commit in $json; set COMMIT=<40-hex>" >&2
    return 2
  fi
  printf '%s\n' "$commit"
}
if [ -z "${COMMIT:-}" ]; then
  COMMIT="$(resolve_pinned_commit "$FIX_COMMIT_PIN" "$ISSUE" "2766")" || exit 2
fi
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
git rev-parse --verify "${COMMIT}^{commit}" >/dev/null 2>&1 || { echo "ERROR: COMMIT not resolvable: $COMMIT" >&2; exit 2; }
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

export PATH="/usr/local/go/bin:${PATH}"
NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1)"
[ -n "$NODE22_BIN" ] && export PATH="$NODE22_BIN:$PATH"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_local}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TMPDIR="${TMPDIR:-$HOME/.cache/ocbuild-$ISSUE/tmp}"
export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-$ISSUE/gocache}"
mkdir -p "$EDIR" "$TMPDIR" "$GOCACHE" "$ROOT/tmp/evidence-$ISSUE"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

provenance() {
  printf '# build=%s # commit=%s # dirty=%s' "$BUILD" "$COMMIT" "$(dirty_flag)"
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\n' >> "$artifact"
}

# extract_tokens <log> — pull `TOKEN=VALUE` lines emitted by fmt.Printf / t.Logf / node --test.
extract_tokens() {
  local log="$1"
  grep -E '[A-Z][A-Za-z0-9_]+=' "$log" \
    | sed -E 's/^[[:space:]#-]+//' \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Eq "^$2=$3\$" "$1"
}

# R1：守卫红绿——修复前的 worktree（<fix>^ + 新用例）必须复现 500 + 孤儿；
# 修复后 HEAD 必须 403 且不建 IAM 账号。
row_r1() {
  local artifact="$EDIR/R1-redgreen.txt"
  local red_log="$ROOT/tmp/evidence-$ISSUE/r1-red.log"
  local green_log="$ROOT/tmp/evidence-$ISSUE/r1-green.log"
  local red_wt="$ROOT/tmp/wt-$ISSUE-red"
  header "$artifact"

  local fix_parent red_tree
  fix_parent="$(git rev-parse "$COMMIT^")"
  rm -rf "$red_wt"
  if ! git worktree add --detach "$red_wt" "$fix_parent" >/dev/null 2>&1; then
    echo "ERROR: cannot create red worktree at $red_wt" >&2
    return 1
  fi
  red_tree="$(git -C "$red_wt" rev-parse HEAD)"
  cp "$ROOT/backend/handlers/create_user_2766_test.go" "$red_wt/backend/handlers/create_user_2766_test.go"

  ( cd "$red_wt/backend" && run_heavy go test ./handlers -run '^TestCreateUser2766_ScopeGuardRedGreen$' -count=1 -v ) > "$red_log" 2>&1
  local red_rc=$?
  git worktree remove --force "$red_wt" >/dev/null 2>&1 || true
  git worktree prune >/dev/null 2>&1 || true

  ( cd "$ROOT/backend" && run_heavy go test ./handlers -run '^TestCreateUser2766_ScopeGuardRedGreen$' -count=1 -v ) > "$green_log" 2>&1
  local green_rc=$?

  printf 'RED_TREE=%s\n' "$red_tree" >> "$artifact"
  printf 'FIX_PARENT=%s\n' "$fix_parent" >> "$artifact"
  printf -- '--- RED (%s) ---\n' "$red_tree" >> "$artifact"
  cat "$red_log" >> "$artifact"
  printf 'RED_GO_TEST_EXIT=%d\n' "$red_rc" >> "$artifact"
  printf -- '--- GREEN (HEAD=%s) ---\n' "$(git rev-parse HEAD)" >> "$artifact"
  cat "$green_log" >> "$artifact"
  printf 'GREEN_GO_TEST_EXIT=%d\n' "$green_rc" >> "$artifact"

  local ok=1
  [ "$red_tree" = "$fix_parent" ] || ok=0
  [ "$red_rc" != "0" ] || ok=0
  [ "$green_rc" = "0" ] || ok=0
  token_is "$artifact" RED_GUARD_HTTP 500 || ok=0
  token_is "$artifact" RED_IAM_CREATE_CALLS 1 || ok=0
  token_is "$artifact" RED_ORPHAN_FLAG 1 || ok=0
  token_is "$artifact" RED_FAIL 1 || ok=0
  token_is "$artifact" GREEN_GUARD_HTTP 403 || ok=0
  token_is "$artifact" GREEN_IAM_CREATE_CALLS 0 || ok=0
  token_is "$artifact" GREEN_ORPHAN_FLAG 0 || ok=0
  token_is "$artifact" GREEN_FAIL 0 || ok=0
  if [ "$ok" = "1" ]; then
    printf 'R1_OK=1\n' >> "$artifact"
    printf '# RESULT=PASS\n' >> "$artifact"
    return 0
  fi
  printf 'R1_OK=0\n' >> "$artifact"
  printf '# RESULT=FAIL\n' >> "$artifact"
  return 1
}

# R2：角色 × 类型 × 范围矩阵 + 绑定失败文案。
row_r2() {
  local artifact="$EDIR/R2-scope-matrix.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  ( cd "$ROOT/backend" && run_heavy go test ./handlers -run '^TestCreateUser2766_' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  token_is "$artifact" MATRIX_CASES 6 || ok=0
  token_is "$artifact" MATRIX_FAIL 0 || ok=0
  token_is "$artifact" CASE_SA_DIRECT_HTTP 403 || ok=0
  token_is "$artifact" CASE_SA_DIRECT_CREATES 0 || ok=0
  token_is "$artifact" CASE_SA_TECH_HTTP 403 || ok=0
  token_is "$artifact" CASE_SA_TECH_CREATES 0 || ok=0
  token_is "$artifact" CASE_SA_SITE_STAFF_HTTP 200 || ok=0
  token_is "$artifact" CASE_SA_SITE_STAFF_BIND_OWN_ORG 1 || ok=0
  token_is "$artifact" CASE_SA_SITE_STAFF_MEMBERS 1 || ok=0
  token_is "$artifact" CASE_SA_SIBLING_HTTP 403 || ok=0
  token_is "$artifact" CASE_SA_SIBLING_CREATES 0 || ok=0
  token_is "$artifact" CASE_MA_DIRECT_HTTP 200 || ok=0
  token_is "$artifact" CASE_MA_DIRECT_MEMBERS 1 || ok=0
  token_is "$artifact" CASE_BIND_FAIL_HTTP 500 || ok=0
  token_is "$artifact" CASE_BIND_FAIL_MSG_CJK 1 || ok=0
  token_is "$artifact" CASE_BIND_FAIL_ASCII_LEAK 0 || ok=0
  token_is "$artifact" GO_TEST_EXIT 0 || ok=0
  if [ "$ok" = "1" ]; then
    printf 'R2_OK=1\n' >> "$artifact"
    printf '# RESULT=PASS\n' >> "$artifact"
    return 0
  fi
  printf 'R2_OK=0\n' >> "$artifact"
  printf '# RESULT=FAIL\n' >> "$artifact"
  return 1
}

# R3：前端纯函数（创建类型派生 + payload 组装）——node --test，无组件渲染。
row_r3() {
  local artifact="$EDIR/R3-frontend-pure.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r3.log"
  header "$artifact"
  ( cd "$ROOT/frontend-pc" && run_heavy node --test tests/staffCreateMode.test.mjs ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'NODE_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  token_is "$artifact" MODE_SITE_ADMIN_TYPE site_staff || ok=0
  token_is "$artifact" MODE_SITE_ADMIN_LOCKED 1 || ok=0
  token_is "$artifact" MODE_SITE_ADMIN_NO_SITE_BLOCKED no-site || ok=0
  token_is "$artifact" MODE_SITE_MEMBER_BLOCKED role || ok=0
  token_is "$artifact" MODE_MERCHANT_ADMIN_TYPE merchant_direct || ok=0
  token_is "$artifact" MODE_SYSTEM_ADMIN_TYPE merchant_direct || ok=0
  token_is "$artifact" MODE_UNKNOWN_DEFAULT merchant_direct || ok=0
  token_is "$artifact" PAYLOAD_SITE_TYPE site_staff || ok=0
  token_is "$artifact" PAYLOAD_SITE_KEEPS_SITE 1 || ok=0
  token_is "$artifact" PAYLOAD_DIRECT_DROPS_SITE 1 || ok=0
  token_is "$artifact" PAYLOAD_AUTOGEN_DROPS_PASSWORD 1 || ok=0
  token_is "$artifact" PAYLOAD_MANUAL_KEEPS_PASSWORD 1 || ok=0
  token_is "$artifact" PAYLOAD_EMAIL_TRIMMED 1 || ok=0
  token_is "$artifact" PAYLOAD_EMPTY_EMAIL_DROPPED 1 || ok=0
  token_is "$artifact" NODE_TEST_EXIT 0 || ok=0
  if [ "$ok" = "1" ]; then
    printf 'R3_OK=1\n' >> "$artifact"
    printf '# RESULT=PASS\n' >> "$artifact"
    return 0
  fi
  printf 'R3_OK=0\n' >> "$artifact"
  printf '# RESULT=FAIL\n' >> "$artifact"
  return 1
}

# R4：页面接线（静态结构断言 + ESLint）。evidence_type: static（Owner 豁免 D6）。
row_r4() {
  local artifact="$EDIR/R4-wiring-static.txt"
  local page="frontend-pc/src/pages/StaffManagement.jsx"
  local util="frontend-pc/src/utils/staffCreateMode.js"
  local log="$ROOT/tmp/evidence-$ISSUE/r4-eslint.log"
  header "$artifact"

  local import_hits uses_hits hardcoded guard_hits locked_hits nosite_hits
  import_hits="$(grep -c "from '../utils/staffCreateMode'" "$page" || true)"
  uses_hits="$(grep -c 'resolveStaffCreateMode(' "$page" || true)"
  hardcoded="$(grep -c "user_type: 'merchant_direct'" "$page" || true)"
  guard_hits="$(grep -c 'disabled={!!createMode.blockedReason}' "$page" || true)"
  locked_hits="$(grep -c 'disabled={!!lockedSiteId}' "$page" || true)"
  nosite_hits="$(grep -c '未找到您的归属网点' "$page" || true)"

  {
    printf '# page=%s\n' "$page"
    printf '# util=%s\n' "$util"
    printf 'IMPORT_MODE_HELPER=%s\n' "$import_hits"
    printf 'PAGE_USES_MODE=%s\n' "$uses_hits"
    printf 'HARDCODED_MERCHANT_DIRECT=%s\n' "$hardcoded"
    printf 'BLOCKED_SUBMIT_GUARD=%s\n' "$guard_hits"
    printf 'SITE_LOCKED_SELECT=%s\n' "$locked_hits"
    printf 'NO_SITE_HINT=%s\n' "$nosite_hits"
    printf 'MODE_CALLSITE:\n'
    grep -n 'resolveStaffCreateMode(' "$page" || true
    printf 'SUBMIT_GUARD_LINE:\n'
    grep -n 'disabled={!!createMode.blockedReason}' "$page" || true
    printf 'LOCKED_SITE_LINE:\n'
    grep -n 'disabled={!!lockedSiteId}' "$page" || true
    printf 'NO_SITE_HINT_LINE:\n'
    grep -n '未找到您的归属网点' "$page" || true
  } >> "$artifact"

  ( cd "$ROOT/frontend-pc" && run_heavy npx eslint src/pages/StaffManagement.jsx src/utils/staffCreateMode.js ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  printf 'ESLINT_EXIT=%d\n' "$rc" >> "$artifact"

  local ok=1
  [ "$import_hits" = "1" ] || ok=0
  [ "$uses_hits" = "1" ] || ok=0
  [ "$hardcoded" = "0" ] || ok=0
  [ "$guard_hits" -ge 1 ] || ok=0
  [ "$locked_hits" -ge 1 ] || ok=0
  [ "$nosite_hits" -ge 1 ] || ok=0
  [ "$rc" = "0" ] || ok=0
  token_is "$artifact" IMPORT_MODE_HELPER 1 || ok=0
  token_is "$artifact" PAGE_USES_MODE 1 || ok=0
  token_is "$artifact" HARDCODED_MERCHANT_DIRECT 0 || ok=0
  token_is "$artifact" BLOCKED_SUBMIT_GUARD 1 || ok=0
  token_is "$artifact" SITE_LOCKED_SELECT 1 || ok=0
  token_is "$artifact" NO_SITE_HINT 1 || ok=0
  token_is "$artifact" ESLINT_EXIT 0 || ok=0
  if [ "$ok" = "1" ]; then
    printf 'R4_OK=1\n' >> "$artifact"
    printf '# RESULT=PASS\n' >> "$artifact"
    return 0
  fi
  printf 'R4_OK=0\n' >> "$artifact"
  printf '# RESULT=FAIL\n' >> "$artifact"
  return 1
}

# R5：核心文档口径（api.md 归属范围契约 + ui.md 角色派生）。
row_r5() {
  local artifact="$EDIR/R5-docs.txt"
  header "$artifact"
  local api="docs/spec/api/api.md"
  local ui="docs/spec/ui/ui.md"

  local api_scope=0 api_orphan=0 api_copy=0 ui_derived=0 ui_siteadmin=0
  if grep -q '可见组织' "$api" && grep -q '40301' "$api"; then api_scope=1; fi
  if grep -q '创建 IAM 账号之前' "$api"; then api_orphan=1; fi
  if grep -q '未能加入目标组织' "$api"; then api_copy=1; fi
  if grep -q '按 `business_role` 派生' "$ui"; then ui_derived=1; fi
  if grep -q '归属网点已锁定' "$ui" && grep -q '未找到您的归属网点' "$ui"; then ui_siteadmin=1; fi

  {
    printf '# api=%s\n' "$api"
    printf '# ui=%s\n' "$ui"
    printf 'API_SCOPE_RULE=%d\n' "$api_scope"
    printf 'API_NO_ORPHAN_RULE=%d\n' "$api_orphan"
    printf 'API_IAM_BIND_COPY=%d\n' "$api_copy"
    printf 'UI_ROLE_DERIVED=%d\n' "$ui_derived"
    printf 'UI_SITE_ADMIN_PATH=%d\n' "$ui_siteadmin"
    printf 'API_SCOPE_LINE:\n'
    grep -n '归属范围前置校验' "$api" || true
    printf 'API_BIND_COPY_LINE:\n'
    grep -n '未能加入目标组织' "$api" || true
    printf 'UI_DERIVED_LINE:\n'
    grep -n '按 `business_role` 派生' "$ui" || true
    printf 'UI_SITE_ADMIN_LINE:\n'
    grep -n '归属网点已锁定' "$ui" || true
  } >> "$artifact"

  local ok=1
  [ "$api_scope" = "1" ] || ok=0
  [ "$api_orphan" = "1" ] || ok=0
  [ "$api_copy" = "1" ] || ok=0
  [ "$ui_derived" = "1" ] || ok=0
  [ "$ui_siteadmin" = "1" ] || ok=0
  if [ "$ok" = "1" ]; then
    printf 'DOCS_EXIT=0\n' >> "$artifact"
  else
    printf 'DOCS_EXIT=1\n' >> "$artifact"
  fi
  if [ "$ok" = "1" ]; then
    printf 'R5_OK=1\n' >> "$artifact"
    printf '# RESULT=PASS\n' >> "$artifact"
    return 0
  fi
  printf 'R5_OK=0\n' >> "$artifact"
  printf '# RESULT=FAIL\n' >> "$artifact"
  return 1
}

# R6：构建 / 编译冒烟 / 格式化 / PC 构建（重命令经 heavy-run，行级不跑全量测试）。
row_r6() {
  local artifact="$EDIR/R6-build.txt"
  local build_log="$ROOT/tmp/evidence-$ISSUE/r6-build.log"
  local smoke_log="$ROOT/tmp/evidence-$ISSUE/r6-smoke.log"
  local pc_log="$ROOT/tmp/evidence-$ISSUE/r6-pc.log"
  header "$artifact"

  ( cd "$ROOT/backend" && run_heavy go build ./... ) > "$build_log" 2>&1
  local build_rc=$?
  ( cd "$ROOT/backend" && run_heavy go test ./... -run '^$' -count=1 ) > "$smoke_log" 2>&1
  local smoke_rc=$?

  local gofmt_out gofmt_diff
  gofmt_out="$(cd "$ROOT/backend" && gofmt -l handlers/user_scope_2766.go handlers/user_staff.go handlers/create_user_2766_test.go 2>&1)"
  gofmt_diff="$(printf '%s\n' "$gofmt_out" | sed '/^[[:space:]]*$/d' | wc -l)"

  ( cd "$ROOT/frontend-pc" && run_heavy npm run build ) > "$pc_log" 2>&1
  local pc_rc=$?

  {
    printf -- '--- go build ./... ---\n'
    cat "$build_log"
    printf 'BUILD_EXIT=%d\n' "$build_rc"
    printf -- '--- go test ./... -run "^\$" (compile smoke) ---\n'
    tail -20 "$smoke_log"
    printf 'COMPILE_SMOKE_EXIT=%d\n' "$smoke_rc"
    printf -- '--- gofmt -l (changed Go files) ---\n'
    printf '%s\n' "${gofmt_out:-(none)}"
    printf 'GOFMT_DIFF=%s\n' "$gofmt_diff"
    printf -- '--- cd frontend-pc && npm run build ---\n'
    tail -20 "$pc_log"
    printf 'PC_BUILD=%d\n' "$pc_rc"
  } >> "$artifact"

  local ok=1
  [ "$build_rc" = "0" ] || ok=0
  [ "$smoke_rc" = "0" ] || ok=0
  [ "$gofmt_diff" = "0" ] || ok=0
  [ "$pc_rc" = "0" ] || ok=0
  token_is "$artifact" BUILD_EXIT 0 || ok=0
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || ok=0
  token_is "$artifact" GOFMT_DIFF 0 || ok=0
  token_is "$artifact" PC_BUILD 0 || ok=0
  if [ "$ok" = "1" ]; then
    printf 'R6_OK=1\n' >> "$artifact"
    printf '# RESULT=PASS\n' >> "$artifact"
    return 0
  fi
  printf 'R6_OK=0\n' >> "$artifact"
  printf '# RESULT=FAIL\n' >> "$artifact"
  return 1
}

FAILED=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
    r6) row_r6 ;;
  esac
  if [ $? -eq 0 ]; then
    printf '%s: PASS\n' "$row"
  else
    printf '%s: FAIL\n' "$row"
    FAILED=1
  fi
done

printf '# RESULT=%s\n' "$([ "$FAILED" = "0" ] && echo PASS || echo FAIL)"
[ "$FAILED" = "0" ] || exit 1
exit 0
