#!/usr/bin/env bash
# verify-2992.sh — Evidence Contract 执行器（#2992 合并后「设置登录账号」写错账户）。
#
# 用法：bash scripts/verify-2992.sh <r1|r2|r3|r4|r5|r6|selfcheck>
#
#   r1 → docs/evidence/2992/R1-expect-identity.txt    （服务端 expect_iam_sub 四形态 + 审计行 + 基线红样）
#   r2 → docs/evidence/2992/R2-conflict-copy.txt      （IAM 409 冲突文案中文收敛）
#   r3 → docs/evidence/2992/R3-credentials-identity.txt（设置页 jsdom 真实渲染/交互）
#   r4 → docs/evidence/2992/R4-bind-target-identity.txt（合并页携带 to_user_id + 基线红样）
#   r5 → docs/evidence/2992/R5-doc-contract.txt       （api.md / wechat-login.md 契约口径）
#   r6 → docs/evidence/2992/R6-weapp-build.txt        （weapp 构建 + 原生 HTML 标签探针）
#
# 每份产物首行：`# build=1.0.<fix 短码> # commit=<fix 完整 sha> # dirty=<true|false>`
# 第二行：`# tree=<HEAD sha>`；正文只有 `KEY=VALUE` 行 + `# RESULT=PASS`。
# #3046/#3125：source scripts/verify-lib.sh；产物首行 verify_lib_provenance、末行 verify_lib_finish 对账；
# selfcheck 只做接线自检（不触发工具链/重命令，不写产物）。
# #3125 R1（fixreview）：provenance 必须先算到变量再落盘（直接重定向进 tracked 产物会让
# lib 的 dirty 判定看到刚被截断的已跟踪文件 → 恒 dirty=true）。
# 重命令（go test、vitest、build:weapp）一律经 ~/.config/opencode/scripts/heavy-run.sh（host 锁）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="e89699a9e1e64c4e1623981a8886c8dea3674baf"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

ISSUE=2992
EDIR="docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/evidence-$ISSUE"

# #3125：接线自检 —— 不执行重命令，只验证 verify-lib 接线（provenance + 合同对账）。
if [ "${1:-}" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi
COMMIT="${FIX_REF:-$FIX_COMMIT_PIN}"
[ -n "${COMMIT:-}" ] || COMMIT="$(git rev-parse HEAD)"
BASE_REF="${BASE_REF:-$(git merge-base origin/develop HEAD 2>/dev/null || git rev-parse HEAD)}"

mkdir -p "$EDIR" "$SCRATCH" "$HOME/.cache/ocbuild-$ISSUE/tmp" "$HOME/.cache/ocbuild-$ISSUE/gocache"
export TMPDIR="${TMPDIR_2992:-$HOME/.cache/ocbuild-$ISSUE/tmp}"
export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-$ISSUE/gocache}"
export PATH="/usr/local/go/bin:$HOME/.local/bin:$HOME/opt/pg/bin:${PATH}"

# 一次性测试库口径（不连 dev/prod 库）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_local}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-2992}"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-3600}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

header() { # <artifact>
  # #3125 R1：先算 provenance（干净树口径），再截断/写入 tracked 产物。
  local line
  mkdir -p "$(dirname "$1")"
  line="$(FIX_REF="$COMMIT" verify_lib_provenance "$ISSUE")" || return 2
  {
    printf '%s\n' "$line"
    printf '# tree=%s\n' "$(git rev-parse HEAD)"
    printf 'BASE_REF=%s\n' "$BASE_REF"
  } > "$1"
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Fxq "$2=$3" "$1"
}

# 冻结合同的 token 名不带行前缀（如 MISMATCH_BLOCKS_FORM），测试产物文件带行前缀（R3_/R4_）。
# 同一取值同时输出两种写法：前缀形态保留（行内自证），无前缀形态是 Evidence Contract 的断言名。
contract_tokens() { # <token-file> <row-prefix> <contract-name...>
  local file="$1" prefix="$2"; shift 2
  local re="" name
  for name in "$@"; do
    re="${re:+$re|}$name"
  done
  sed -E "s/^${prefix}_(${re})=/\\1=/" "$file" | sort -u
}

finish() { # <artifact> <row>
  local rc
  printf '%s_OK=1\n' "$2" >> "$1"
  verify_lib_finish "$ISSUE" | tee -a "$1"
  rc=${PIPESTATUS[0]}
  return "$rc"
}

fail() { # <artifact> <reason>
  printf 'NOTE=%s\n' "$2" >> "$1"
  verify_lib_result fail | tee -a "$1"
  echo "$1: FAIL ($2)"
  return 1
}

NODE_NOTE="system"
if [ -s "$HOME/.nvm/nvm.sh" ]; then
  # shellcheck disable=SC1090
  . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1 || true
  if nvm use 22 >/dev/null 2>&1; then NODE_NOTE="nvm-22"; fi
fi
export NODE_NOTE

require_tools() { # <artifact> <tools...>
  local artifact="$1"; shift
  local missing=""
  local t
  for t in "$@"; do
    command -v "$t" >/dev/null 2>&1 || missing="$missing $t"
  done
  if [ -n "$missing" ]; then
    printf 'INFRA_MISSING=%s\n' "$(echo "$missing" | tr -d ' ')" >> "$artifact"
    fail "$artifact" "INFRA_MISSING:$missing"
    exit 2
  fi
}

# ---------------------------------------------------------------- r1（服务端目标身份强制）
row_r1() {
  local artifact="$EDIR/R1-expect-identity.txt" log="$SCRATCH/r1.log"
  header "$artifact"
  require_tools "$artifact" go git
  : > "$log"
  ( cd backend && run_heavy go test ./handlers -run '^TestUpdateCurrentUserExpectIAMSub2992$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  grep -oE '(EXPECT_MATCH_ALLOW|EXPECT_MISMATCH_DENY|MISMATCH_CODE|MISMATCH_NO_IAM_CALL|MISMATCH_NO_LOCAL_WRITE|MISMATCH_AUDIT_ROW|EXPECT_ABSENT_ALLOW|NON_CREDENTIAL_IGNORES_EXPECT|R1_MISMATCH)=[0-9]+' "$log" \
    | sort -u >> "$artifact"
  printf 'R1_GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  # 红样对照：修复前基线没有任何 expect_iam_sub 校验（不复制旧实现）。
  local base_guard=0
  if [ "$(git show "$BASE_REF:backend/handlers/user_staff.go" 2>/dev/null | grep -c 'expect_iam_sub')" = "0" ]; then
    base_guard=1
  fi
  printf 'BASE_NO_EXPECT_GUARD=%d\n' "$base_guard" >> "$artifact"

  token_is "$artifact" EXPECT_MATCH_ALLOW 1 || { fail "$artifact" EXPECT_MATCH_ALLOW; return 1; }
  token_is "$artifact" EXPECT_MISMATCH_DENY 1 || { fail "$artifact" EXPECT_MISMATCH_DENY; return 1; }
  token_is "$artifact" MISMATCH_CODE 40304 || { fail "$artifact" MISMATCH_CODE; return 1; }
  token_is "$artifact" MISMATCH_NO_IAM_CALL 1 || { fail "$artifact" MISMATCH_NO_IAM_CALL; return 1; }
  token_is "$artifact" MISMATCH_NO_LOCAL_WRITE 1 || { fail "$artifact" MISMATCH_NO_LOCAL_WRITE; return 1; }
  token_is "$artifact" MISMATCH_AUDIT_ROW 1 || { fail "$artifact" MISMATCH_AUDIT_ROW; return 1; }
  token_is "$artifact" EXPECT_ABSENT_ALLOW 1 || { fail "$artifact" EXPECT_ABSENT_ALLOW; return 1; }
  token_is "$artifact" NON_CREDENTIAL_IGNORES_EXPECT 1 || { fail "$artifact" NON_CREDENTIAL_IGNORES_EXPECT; return 1; }
  token_is "$artifact" R1_MISMATCH 0 || { fail "$artifact" R1_MISMATCH; return 1; }
  token_is "$artifact" R1_GO_TEST_EXIT 0 || { fail "$artifact" R1_GO_TEST_EXIT; return 1; }
  token_is "$artifact" BASE_NO_EXPECT_GUARD 1 || { fail "$artifact" BASE_NO_EXPECT_GUARD; return 1; }
  finish "$artifact" R1
}

# ---------------------------------------------------------------- r2（409 冲突文案）
row_r2() {
  local artifact="$EDIR/R2-conflict-copy.txt" log="$SCRATCH/r2.log"
  header "$artifact"
  require_tools "$artifact" go
  : > "$log"
  ( cd backend && run_heavy go test ./handlers -run '^TestUpdateCurrentUserConflictCopy2992$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  grep -oE '(CONFLICT_USERNAME_ZH|CONFLICT_USERNAME_UPPER_ZH|CONFLICT_EMAIL_ZH|CONFLICT_PHONE_ZH|ASCII_LEAK|R2_MISMATCH)=[0-9]+' "$log" \
    | sort -u >> "$artifact"
  printf 'R2_GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  token_is "$artifact" CONFLICT_USERNAME_ZH 1 || { fail "$artifact" CONFLICT_USERNAME_ZH; return 1; }
  token_is "$artifact" CONFLICT_USERNAME_UPPER_ZH 1 || { fail "$artifact" CONFLICT_USERNAME_UPPER_ZH; return 1; }
  token_is "$artifact" CONFLICT_EMAIL_ZH 1 || { fail "$artifact" CONFLICT_EMAIL_ZH; return 1; }
  token_is "$artifact" CONFLICT_PHONE_ZH 1 || { fail "$artifact" CONFLICT_PHONE_ZH; return 1; }
  token_is "$artifact" ASCII_LEAK 0 || { fail "$artifact" ASCII_LEAK; return 1; }
  token_is "$artifact" R2_MISMATCH 0 || { fail "$artifact" R2_MISMATCH; return 1; }
  token_is "$artifact" R2_GO_TEST_EXIT 0 || { fail "$artifact" R2_GO_TEST_EXIT; return 1; }
  finish "$artifact" R2
}

# ---------------------------------------------------------------- r3（设置页渲染/交互）
row_r3() {
  local artifact="$EDIR/R3-credentials-identity.txt" tokens="$SCRATCH/r3-tokens.txt" log="$SCRATCH/r3.log"
  header "$artifact"
  require_tools "$artifact" node npx
  [ -d frontend-mobile/node_modules ] || {
    printf 'INFRA_MISSING=frontend-mobile/node_modules\n' >> "$artifact"
    fail "$artifact" INFRA_MISSING_node_modules
    exit 2
  }
  [ "$NODE_NOTE" = "nvm-22" ] || {
    printf 'INFRA_MISSING=nvm-22\n' >> "$artifact"
    fail "$artifact" INFRA_MISSING_node22
    exit 2
  }
  rm -f "$tokens"
  : > "$log"
  ( cd frontend-mobile && R3_TOKEN_FILE="$tokens" run_heavy ./node_modules/.bin/vitest run \
      --config vitest.config.js scripts/page-smoke/credentials-identity-2992.test.jsx ) > "$log" 2>&1
  local rc=$?
  [ -f "$tokens" ] || { fail "$artifact" "R3_NO_TOKENS"; return 1; }
  sort -u "$tokens" >> "$artifact"
  contract_tokens "$tokens" R3 \
    MISMATCH_BLOCKS_FORM MISMATCH_ALERT_ZH MISMATCH_CLEARS_TOKEN MATCH_ALLOWS_FORM \
    PUT_EXPECT_PRESENT PUT_EXPECT_MATCHES_TOKEN FORBIDDEN_40304_HANDLED >> "$artifact"
  printf 'R3_VITEST_EXIT=%d\n' "$rc" >> "$artifact"

  token_is "$artifact" MISMATCH_BLOCKS_FORM 1 || { fail "$artifact" MISMATCH_BLOCKS_FORM; return 1; }
  token_is "$artifact" MISMATCH_ALERT_ZH 1 || { fail "$artifact" MISMATCH_ALERT_ZH; return 1; }
  token_is "$artifact" MISMATCH_CLEARS_TOKEN 1 || { fail "$artifact" MISMATCH_CLEARS_TOKEN; return 1; }
  token_is "$artifact" MATCH_ALLOWS_FORM 1 || { fail "$artifact" MATCH_ALLOWS_FORM; return 1; }
  token_is "$artifact" PUT_EXPECT_PRESENT 1 || { fail "$artifact" PUT_EXPECT_PRESENT; return 1; }
  token_is "$artifact" PUT_EXPECT_MATCHES_TOKEN 1 || { fail "$artifact" PUT_EXPECT_MATCHES_TOKEN; return 1; }
  token_is "$artifact" FORBIDDEN_40304_HANDLED 1 || { fail "$artifact" FORBIDDEN_40304_HANDLED; return 1; }
  token_is "$artifact" R3_MISMATCH 0 || { fail "$artifact" R3_MISMATCH; return 1; }
  token_is "$artifact" R3_VITEST_EXIT 0 || { fail "$artifact" R3_VITEST_EXIT; return 1; }
  finish "$artifact" R3
}

# ---------------------------------------------------------------- r4（合并页传目标身份）
row_r4() {
  local artifact="$EDIR/R4-bind-target-identity.txt" tokens="$SCRATCH/r4-tokens.txt" log="$SCRATCH/r4.log"
  header "$artifact"
  require_tools "$artifact" node
  rm -f "$tokens"
  : > "$log"
  ( cd frontend-mobile && R4_TOKEN_FILE="$tokens" run_heavy ./node_modules/.bin/vitest run \
      --config vitest.config.js scripts/page-smoke/bind-needs-merge.test.jsx ) > "$log" 2>&1
  local rc=$?
  [ -f "$tokens" ] || { fail "$artifact" "R4_NO_TOKENS"; return 1; }
  sort -u "$tokens" >> "$artifact"
  contract_tokens "$tokens" R4 \
    CREDENTIALS_URL_HAS_TO_USER_ID CREDENTIALS_URL_HAS_USERNAME MERGED_COPY_KEEPS_SWITCH >> "$artifact"
  printf 'R4_VITEST_EXIT=%d\n' "$rc" >> "$artifact"

  # 红样对照：基线合并页只传 username，没有 to_user_id。
  local base_bind=0
  if [ "$(git show "$BASE_REF:frontend-mobile/src/pages-weapp/bind/Bind.jsx" 2>/dev/null | grep -c 'to_user_id=')" = "0" ]; then
    base_bind=1
  fi
  printf 'BASE_BIND_NO_TO_USER_ID=%d\n' "$base_bind" >> "$artifact"

  token_is "$artifact" CREDENTIALS_URL_HAS_TO_USER_ID 1 || { fail "$artifact" CREDENTIALS_URL_HAS_TO_USER_ID; return 1; }
  token_is "$artifact" CREDENTIALS_URL_HAS_USERNAME 1 || { fail "$artifact" CREDENTIALS_URL_HAS_USERNAME; return 1; }
  token_is "$artifact" MERGED_COPY_KEEPS_SWITCH 1 || { fail "$artifact" MERGED_COPY_KEEPS_SWITCH; return 1; }
  token_is "$artifact" R4_MISMATCH 0 || { fail "$artifact" R4_MISMATCH; return 1; }
  token_is "$artifact" R4_VITEST_EXIT 0 || { fail "$artifact" R4_VITEST_EXIT; return 1; }
  token_is "$artifact" BASE_BIND_NO_TO_USER_ID 1 || { fail "$artifact" BASE_BIND_NO_TO_USER_ID; return 1; }
  finish "$artifact" R4
}

# ---------------------------------------------------------------- r5（契约文档口径）
token_grep() { # <file> <fixed-string> → 1/0
  if grep -Fq -- "$2" "$1" 2>/dev/null; then echo 1; else echo 0; fi
}

row_r5() {
  local artifact="$EDIR/R5-doc-contract.txt"
  local api="docs/spec/api/api.md" login="docs/topics/wechat/wechat-login.md"
  header "$artifact"

  local v_expect_sub v_40304 v_conflict v_invariant v_login_sub mismatch=0
  v_expect_sub="$(token_grep "$api" 'expect_iam_sub')"
  v_40304="$(token_grep "$api" '40304')"
  v_conflict="$(token_grep "$api" '邮箱已被占用，请换一个')"
  v_invariant="$(token_grep "$login" '合并后的会话主体不变量')"
  v_login_sub="$(token_grep "$login" 'expect_iam_sub')"

  printf 'DOC_API_EXPECT_SUB=%s\n' "$v_expect_sub" >> "$artifact"
  printf 'DOC_API_40304=%s\n' "$v_40304" >> "$artifact"
  printf 'DOC_API_CONFLICT_ZH=%s\n' "$v_conflict" >> "$artifact"
  printf 'DOC_LOGIN_MERGE_INVARIANT=%s\n' "$v_invariant" >> "$artifact"
  printf 'DOC_LOGIN_EXPECT_SUB=%s\n' "$v_login_sub" >> "$artifact"

  # roll-up：任一 DOC_* 不为期望值即 >0（与 R1–R4 的 *_MISMATCH 同口径，不写死 0）。
  [ "$v_expect_sub" = "1" ] || mismatch=$((mismatch + 1))
  [ "$v_40304" = "1" ] || mismatch=$((mismatch + 1))
  [ "$v_conflict" = "1" ] || mismatch=$((mismatch + 1))
  [ "$v_invariant" = "1" ] || mismatch=$((mismatch + 1))
  [ "$v_login_sub" = "1" ] || mismatch=$((mismatch + 1))
  printf 'R5_MISMATCH=%d\n' "$mismatch" >> "$artifact"

  token_is "$artifact" R5_MISMATCH 0 || { fail "$artifact" R5_MISMATCH; return 1; }
  token_is "$artifact" DOC_API_EXPECT_SUB 1 || { fail "$artifact" DOC_API_EXPECT_SUB; return 1; }
  token_is "$artifact" DOC_API_40304 1 || { fail "$artifact" DOC_API_40304; return 1; }
  token_is "$artifact" DOC_API_CONFLICT_ZH 1 || { fail "$artifact" DOC_API_CONFLICT_ZH; return 1; }
  token_is "$artifact" DOC_LOGIN_MERGE_INVARIANT 1 || { fail "$artifact" DOC_LOGIN_MERGE_INVARIANT; return 1; }
  token_is "$artifact" DOC_LOGIN_EXPECT_SUB 1 || { fail "$artifact" DOC_LOGIN_EXPECT_SUB; return 1; }
  finish "$artifact" R5
}

# ---------------------------------------------------------------- r6（weapp 构建 + 原生标签探针）
row_r6() {
  local artifact="$EDIR/R6-weapp-build.txt" log="$SCRATCH/r6.log"
  header "$artifact"
  require_tools "$artifact" node npm
  [ "$NODE_NOTE" = "nvm-22" ] || {
    printf 'INFRA_MISSING=nvm-22\n' >> "$artifact"
    fail "$artifact" INFRA_MISSING_node22
    exit 2
  }
  : > "$log"
  ( cd frontend-mobile && run_heavy npm run build:weapp ) > "$log" 2>&1
  local build_rc=$?
  printf 'BUILD_WEAPP_EXIT=%d\n' "$build_rc" >> "$artifact"

  local raw=0 page_raw=0
  if [ -d frontend-mobile/dist-weapp ]; then
    raw="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' frontend-mobile/dist-weapp \
      --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l)"
    page_raw="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      frontend-mobile/dist-weapp/pages-weapp/credentials frontend-mobile/dist-weapp/pages-weapp/bind \
      --include='*.wxml' 2>/dev/null | wc -l)"
  fi
  raw="$(printf '%s' "$raw" | tr -d '[:space:]')"
  page_raw="$(printf '%s' "$page_raw" | tr -d '[:space:]')"
  printf 'WEAPP_NATIVE_HTML=%s\n' "$raw" >> "$artifact"
  printf 'WEAPP_NATIVE_HTML_TOUCHED_PAGES=%s\n' "$page_raw" >> "$artifact"
  printf 'NODE=%s\n' "$NODE_NOTE" >> "$artifact"

  # roll-up：构建非 0 或任一原生标签命中即 >0（不写死 0）。
  local mismatch=0
  [ "$build_rc" = "0" ] || mismatch=$((mismatch + 1))
  [ "$raw" = "0" ] || mismatch=$((mismatch + 1))
  [ "$page_raw" = "0" ] || mismatch=$((mismatch + 1))
  printf 'R6_MISMATCH=%d\n' "$mismatch" >> "$artifact"

  token_is "$artifact" R6_MISMATCH 0 || { fail "$artifact" R6_MISMATCH; return 1; }
  token_is "$artifact" BUILD_WEAPP_EXIT 0 || { fail "$artifact" BUILD_WEAPP_EXIT; return 1; }
  token_is "$artifact" WEAPP_NATIVE_HTML 0 || { fail "$artifact" WEAPP_NATIVE_HTML; return 1; }
  token_is "$artifact" WEAPP_NATIVE_HTML_TOUCHED_PAGES 0 || { fail "$artifact" WEAPP_NATIVE_HTML_TOUCHED_PAGES; return 1; }
  finish "$artifact" R6
}

ROW="${1:-}"
case "$ROW" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
  r6) row_r6 ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5|r6>" >&2
    exit 2 ;;
esac

rc=$?
if [ "$rc" = "0" ]; then
  echo "$ROW: PASS"
else
  echo "$ROW: FAIL"
fi
exit "$rc"
