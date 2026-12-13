#!/usr/bin/env bash
# #3263 证据/回归测试：调度报表并入 `PLATFORM_ADMIN`（D1）+ 旧工具缺失显式降级（D2）
# + 其余必需 token 仍 fail-closed（D3）+ 文档口径（D5）+ 既有夹具回归（R6/R7）。
#
# 全离线：fake gh（记录调用 / 可注入失败码）、fake reconcile（按场景输出 token）、
# 沙箱 HOME + XDG_STATE_HOME。绝不发真实 Issue、绝不读真实库、绝不写仓库外状态。
# 既有夹具（`..._2625.sh` / `..._2631.sh`）**逐字不改**，R6/R7 只复跑它们。
#
# 用法：
#   bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r1   # 报表/正文含 PLATFORM_ADMIN 计数
#   bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r2   # 旧工具缺 token → unknown + 显式降级
#   bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r3   # 其余必需 token 缺失仍 fail-closed
#   bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r4   # 零差异夜报归档含该计数
#   bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r5   # 文档口径同步（静态断言）
#   bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r6   # 既有 #2625 夹具 r2 回归
#   bash scripts/tests/test_reconcile_user_cache_cron_3263.sh r7   # 既有 #2631 夹具 h1 回归
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO" || exit 2

ISSUE=3263
RUNNER="scripts/reconcile-user-cache-cron.sh"
HARNESS_2625="scripts/tests/test_reconcile_user_cache_cron_2625.sh"
HARNESS_2631="scripts/tests/test_reconcile_user_cache_cron_2631.sh"
DOC="docs/ops/user-cache-reconcile.md"
ROW="${1:-}"

# ---------------------------------------------------------------- provenance
HEAD_SHA="$(git rev-parse HEAD)"
FIX_REF="${FIX_COMMIT:-$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)}"
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}" 2>/dev/null || git rev-parse HEAD)"
if ! git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null; then
  echo "FATAL: FIX_COMMIT is not an ancestor of HEAD" >&2
  exit 3
fi
FIX_SHORT="$(git rev-parse --short=8 "$FIX_SHA")"
DIRTY=false
if [ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp')" ]; then
  DIRTY=true
fi
echo "# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
echo "GENERATED_AT_HEAD=$HEAD_SHA"

# ------------------------------------------------------------------- helpers
TMP="$(mktemp -d "${TMPDIR:-$REPO/tmp}/reconcile-cron-$ISSUE.XXXXXX")" || exit 2
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

FAILED=0
expect() { # name expected actual
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    printf '%s=%s\n' "$name" "$actual"
  else
    printf '%s=MISMATCH(expected=%s actual=%s)\n' "$name" "$expected" "$actual"
    FAILED=1
  fi
}
tok() { # file name
  grep -E "^$2=" "$1" 2>/dev/null | head -n 1 | cut -d= -f2-
}
count_lines() { # file pattern -> 出现行数（无匹配为 0）
  grep -cE "$2" "$1" 2>/dev/null | tr -d ' ' || true
}
count_fixed() { # file fixed-string -> 出现行数（无匹配为 0）
  grep -Fxc "$2" "$1" 2>/dev/null | tr -d ' ' || true
}
count_gh_create() { # title-fragment -> 带该片段的 issue create 调用数（0 若无）
  grep -F 'issue create' "$GH_LOG" 2>/dev/null | grep -Fc -- "$1" 2>/dev/null | tr -d ' ' || true
}
has() { # file pattern -> 1 if 命中, else 0（不受出现次数影响）
  if grep -qE "$2" "$1" 2>/dev/null; then echo 1; else echo 0; fi
}
line_no() { # file fixed-string -> 首次命中的行号（无命中为 0）
  grep -Fxn "$2" "$1" 2>/dev/null | head -n 1 | cut -d: -f1 | tr -d ' ' || true
}
finish() {
  if [ "$FAILED" = "0" ]; then
    echo "TEST_EXIT=0"
    echo "RESULT: PASS"
    exit 0
  fi
  echo "TEST_EXIT=1"
  echo "RESULT: FAIL"
  exit 1
}

mkdir -p "$TMP/fakebin" "$TMP/home" "$TMP/state"
SANDBOX_HOME="$TMP/home"
SANDBOX_STATE="$TMP/state"
GH_LOG="$TMP/gh.log"
GH_BODY_DIR="$TMP/gh-bodies"
mkdir -p "$GH_BODY_DIR"
: > "$GH_LOG"

cat > "$TMP/fakebin/gh" <<'FAKEGH'
#!/usr/bin/env bash
# fake gh：记录每次调用；list 结果由 FAKE_GH_LIST_JSON 控制；create/comment 返回固定 URL。
printf '%s\n' "$*" >> "$GH_LOG"
cmd="${1:-}"; sub="${2:-}"
case "$cmd $sub" in
  "issue list")
    printf '%s\n' "${FAKE_GH_LIST_JSON:-[]}"
    exit 0
    ;;
  "issue create")
    body=""
    prev=""
    for a in "$@"; do
      [ "$prev" = "--body-file" ] && body="$a"
      prev="$a"
    done
    if [ -n "$body" ] && [ -d "$GH_BODY_DIR" ]; then
      cp "$body" "$GH_BODY_DIR/create-$(date +%s%N).md" 2>/dev/null || true
    fi
    if [ "${FAKE_GH_CREATE_RC:-0}" != "0" ]; then
      echo "HTTP 401: Bad credentials (fake)" >&2
      exit "${FAKE_GH_CREATE_RC}"
    fi
    printf 'https://github.com/fake/repo/issues/%s\n' "${FAKE_GH_CREATE_NUMBER:-777}"
    exit 0
    ;;
  "issue comment")
    body=""
    prev=""
    for a in "$@"; do
      [ "$prev" = "--body-file" ] && body="$a"
      prev="$a"
    done
    if [ -n "$body" ] && [ -d "$GH_BODY_DIR" ]; then
      cp "$body" "$GH_BODY_DIR/comment-$(date +%s%N).md" 2>/dev/null || true
    fi
    exit 0
    ;;
esac
exit 0
FAKEGH
chmod +x "$TMP/fakebin/gh"

cat > "$TMP/fake-reconcile.sh" <<'FAKERECON'
#!/usr/bin/env bash
# fake 对账：按 FAKE_RECONCILE_MODE 输出 JSON token / rows。
#   admin1        有差异（1 条 TENANT_MISMATCH）+ PLATFORM_ADMIN=1
#   legacy        有差异，但 token JSON **无** PLATFORM_ADMIN 键（旧工具）
#   no_member_only 有差异，有 PLATFORM_ADMIN，但缺 MEMBER_ONLY（其余必需 token 场景）
#   zero_admin2   零差异 + PLATFORM_ADMIN=2
mode="${FAKE_RECONCILE_MODE:-admin1}"
base='{"RECONCILE_DATE":"fixture","RECONCILE_SOURCE":"fixture","USERS_LOCAL":"10","USERS_IAM_ACTIVE":"10","TENANT_MISMATCH":"0","ORG_MISMATCH":"0","NIL_UUID":"0","MISSING_LOCAL":"0","ORPHAN_LOCAL":"0","ROLE_MISMATCH":"0","ROLE_UNVERIFIED":"0","CONTEXT_AMBIGUOUS":"0","MEMBER_ONLY":"0","IAM_MISSING":"0","ORG_UNRESOLVED":"0","ROLE_REPAIR_SUPPORTED":"0","DB_WRITES":"0"}'
diff_rows='[{"iam_sub":"u-a","category":"TENANT_MISMATCH","local":"tenant=P","iam":"tenant=R","email":"a@x"}]'
case "$mode" in
  admin1)
    jq -n --argjson t "$base" --argjson r "$diff_rows" \
      '{tokens:($t + {TENANT_MISMATCH:"1", PLATFORM_ADMIN:"1"}), rows:$r}'
    ;;
  legacy)
    jq -n --argjson t "$base" --argjson r "$diff_rows" \
      '{tokens:($t + {TENANT_MISMATCH:"1"}), rows:$r}'
    ;;
  no_member_only)
    jq -n --argjson t "$base" --argjson r "$diff_rows" \
      '{tokens:(($t + {TENANT_MISMATCH:"1", PLATFORM_ADMIN:"1"}) | del(.MEMBER_ONLY)), rows:$r}'
    ;;
  zero_admin2)
    jq -n --argjson t "$base" \
      '{tokens:($t + {PLATFORM_ADMIN:"2"}), rows:[]}'
    ;;
  *)
    echo "unknown fake mode" >&2
    exit 2
    ;;
esac
FAKERECON
chmod +x "$TMP/fake-reconcile.sh"

run_runner() { # outfile args...
  local out="$1"; shift
  HOME="$SANDBOX_HOME" XDG_STATE_HOME="$SANDBOX_STATE" \
  PATH="$TMP/fakebin:$PATH" GH_LOG="$GH_LOG" GH_BODY_DIR="$GH_BODY_DIR" \
  GH_BIN="$TMP/fakebin/gh" RECONCILE_BIN="$TMP/fake-reconcile.sh" \
  BEACONIAM_DB_NAME="beaconiam_x" TUNELOOP_DB_NAME="tuneloop_x" \
  FAKE_RECONCILE_MODE="${FAKE_RECONCILE_MODE:-admin1}" \
  FAKE_GH_LIST_JSON="${FAKE_GH_LIST_JSON:-[]}" \
  FAKE_GH_CREATE_NUMBER="${FAKE_GH_CREATE_NUMBER:-777}" \
  FAKE_GH_CREATE_RC="${FAKE_GH_CREATE_RC:-0}" \
  bash "$RUNNER" "$@" > "$out" 2>&1
  printf '%s' "$?"
}

latest_create_body() { ls -1 "$GH_BODY_DIR"/create-*.md 2>/dev/null | head -n 1; }

ARCHIVE_DIR="$SANDBOX_STATE/tuneloop/reconcile"

case "$ROW" in
r1)
  # 有差异（1 条 TENANT_MISMATCH）+ 工具 PLATFORM_ADMIN=1：
  # 差异单正文与归档 .txt 各恰一处 PLATFORM_ADMIN=1，且行序在 MEMBER_ONLY 之后、IAM_MISSING 之前。
  : > "$GH_LOG"; rm -f "$GH_BODY_DIR"/*.md
  R1_OUT="$TMP/r1-report-token.txt"
  R1_RC="$(FAKE_RECONCILE_MODE=admin1 run_runner "$R1_OUT" --date 2027-04-01)"
  sed 's/^/  /' "$R1_OUT"
  expect R1_RUNNER_EXIT 0 "$R1_RC"
  expect R1_ADMIN_TOKEN 1 "$(tok "$R1_OUT" PLATFORM_ADMIN)"
  expect R1_ADMIN_MISSING 0 "$(tok "$R1_OUT" PLATFORM_ADMIN_MISSING)"
  expect R1_ISSUE_CREATED 1 "$(grep -c 'issue create' "$GH_LOG" | tr -d ' ')"
  BODY="$(latest_create_body)"
  expect R1_ALERT_BODY_PRESENT 1 "$([ -n "$BODY" ] && echo 1 || echo 0)"
  expect R1_ALERT_BODY_ADMIN 1 "$(count_fixed "$BODY" 'PLATFORM_ADMIN=1')"
  expect R1_ARCHIVE_ADMIN 1 "$(count_fixed "$ARCHIVE_DIR/2027-04-01.txt" 'PLATFORM_ADMIN=1')"
  R1_MEMBER_LINE="$(line_no "$BODY" 'MEMBER_ONLY=0')"
  R1_ADMIN_LINE="$(line_no "$BODY" 'PLATFORM_ADMIN=1')"
  R1_IAM_LINE="$(line_no "$BODY" 'IAM_MISSING=0')"
  if [ -n "$R1_MEMBER_LINE" ] && [ -n "$R1_ADMIN_LINE" ] && [ -n "$R1_IAM_LINE" ] \
     && [ "$R1_MEMBER_LINE" -lt "$R1_ADMIN_LINE" ] && [ "$R1_ADMIN_LINE" -lt "$R1_IAM_LINE" ]; then
    echo "R1_BODY_ORDER_OK=1"
  else
    echo "R1_BODY_ORDER_OK=0"
    echo "R1_BODY_ORDER_LINES member=${R1_MEMBER_LINE:-none} admin=${R1_ADMIN_LINE:-none} iam=${R1_IAM_LINE:-none}"
    FAILED=1
  fi
  # 负例守门：正文里该计数行只能出现一次（不得重复堆叠/追加第二份报表）
  expect R1_BODY_ADMIN_EXACTLY_ONCE 1 "$([ "$(count_lines "$BODY" '^PLATFORM_ADMIN=')" = "1" ] && echo 1 || echo 0)"
  finish  ;;

r2)
  # 旧工具（token JSON 无 PLATFORM_ADMIN）+ 1 条差异：不硬失败，记 unknown + MISSING=1，不冒充 0。
  : > "$GH_LOG"; rm -f "$GH_BODY_DIR"/*.md
  R2_OUT="$TMP/r2-legacy-degrade.txt"
  R2_RC="$(FAKE_RECONCILE_MODE=legacy run_runner "$R2_OUT" --date 2027-04-02)"
  sed 's/^/  /' "$R2_OUT"
  expect R2_RUNNER_EXIT 0 "$R2_RC"
  expect R2_VALUE_UNKNOWN 1 "$([ "$(tok "$R2_OUT" PLATFORM_ADMIN)" = "unknown" ] && echo 1 || echo 0)"
  expect R2_MISSING_FLAG 1 "$(tok "$R2_OUT" PLATFORM_ADMIN_MISSING)"
  BODY="$(latest_create_body)"
  expect R2_BODY_PRESENT 1 "$([ -n "$BODY" ] && echo 1 || echo 0)"
  expect R2_BODY_UNKNOWN 1 "$(count_fixed "$BODY" 'PLATFORM_ADMIN=unknown')"
  expect R2_BODY_HINT 1 "$(has "$BODY" '与运行器同批覆盖')"
  expect R2_ARCHIVE_UNKNOWN 1 "$(count_fixed "$ARCHIVE_DIR/2027-04-02.txt" 'PLATFORM_ADMIN=unknown')"
  # 负例：不得把「工具没给」写成 0（0 会被读成「已排除的平台管理员=0」）
  expect R2_NOT_ZERO 1 "$([ "$(has "$BODY" '^PLATFORM_ADMIN=0$')" = "0" ] && [ "$(has "$ARCHIVE_DIR/2027-04-02.txt" '^PLATFORM_ADMIN=0$')" = "0" ] && echo 1 || echo 0)"
  finish
  ;;

r3)
  # 缺既有必需 token（MEMBER_ONLY）：仍 fail-closed → 建失败单、不建差异单、exit 2。
  : > "$GH_LOG"; rm -f "$GH_BODY_DIR"/*.md
  R3_OUT="$TMP/r3-required-token-control.txt"
  R3_RC="$(FAKE_RECONCILE_MODE=no_member_only run_runner "$R3_OUT" --date 2027-04-03)"
  sed 's/^/  /' "$R3_OUT"
  expect R3_RUNNER_EXIT 2 "$R3_RC"
  BODY="$(latest_create_body)"
  expect R3_REASON_MEMBER_ONLY 1 "$(has "$BODY" 'missing token MEMBER_ONLY')"
  expect R3_FAILURE_ISSUE 1 "$(count_gh_create '用户缓存对账失败')"
  expect R3_DIFF_ISSUE_CREATED 0 "$(count_gh_create '用户缓存对账差异')"
  expect R3_NO_PASS 0 "$(grep -c '^RESULT: PASS' "$R3_OUT" | tr -d ' ')"
  finish
  ;;

r4)
  # 零差异（PLATFORM_ADMIN=2）：夜报归档 .txt 与 .json 都带该计数，且零 GH 调用。
  : > "$GH_LOG"; rm -f "$GH_BODY_DIR"/*.md
  R4_OUT="$TMP/r4-zero-diff-report.txt"
  R4_RC="$(FAKE_RECONCILE_MODE=zero_admin2 run_runner "$R4_OUT" --date 2027-04-04)"
  sed 's/^/  /' "$R4_OUT"
  expect R4_RUNNER_EXIT 0 "$R4_RC"
  expect R4_GH_CALLS 0 "$(tok "$R4_OUT" GH_CALLS)"
  expect R4_ARCHIVE_ADMIN 2 "$(tok "$ARCHIVE_DIR/2027-04-04.txt" PLATFORM_ADMIN)"
  expect R4_ARCHIVE_JSON_ADMIN 2 "$(jq -r '.tokens.PLATFORM_ADMIN // ""' "$ARCHIVE_DIR/2027-04-04.json" 2>/dev/null)"
  finish
  ;;

r5)
  # 文档口径（静态断言）：已并入 + 降级语义；旧缺口表述 0 处；§5 说明夜报沿用同一 token 集。
  expect R5_DOC_CRON_TOKEN 1 "$(has "$DOC" '调度报表已并入')"
  expect R5_DOC_STALE_GAP_GONE 1 "$([ "$(has "$DOC" '尚未并入该 token')" = "0" ] && echo 1 || echo 0)"
  expect R5_DOC_DEGRADE 1 "$([ "$(has "$DOC" 'PLATFORM_ADMIN_MISSING')" = "1" ] && [ "$(has "$DOC" 'PLATFORM_ADMIN=unknown')" = "1" ] && [ "$(has "$DOC" '沿用\*\*同一个 token 集\*\*')" = "1" ] && echo 1 || echo 0)"
  finish
  ;;

r6)
  # 既有 #2625 夹具 r2 回归（夹具逐字未改）：复跑仍全绿。
  R6_OUT="$TMP/r6-regress-2625-raw.txt"
  bash "$HARNESS_2625" r2 > "$R6_OUT" 2>&1
  R6_RC=$?
  sed 's/^/  /' "$R6_OUT"
  expect R6_2625_R2_EXIT 0 "$R6_RC"
  # 只看夹具自身的末行结论（内层 runner 的 RESULT 行也会出现在同一产物里，不得混算）
  expect R6_2625_RESULT_PASS 1 "$(tail -n 1 "$R6_OUT" | grep -c '^RESULT: PASS' | tr -d ' ')"
  finish
  ;;

r7)
  # 既有 #2631 夹具 h1 回归（夹具逐字未改）：同日两次只升级 1 条评论。
  R7_OUT="$TMP/r7-regress-2631-raw.txt"
  bash "$HARNESS_2631" h1 > "$R7_OUT" 2>&1
  R7_RC=$?
  sed 's/^/  /' "$R7_OUT"
  expect R7_2631_H1_EXIT 0 "$R7_RC"
  expect R7_2631_RUN1_ESCALATED 1 "$(tok "$R7_OUT" H1_RUN1_ESCALATED)"
  expect R7_2631_RUN2_COMMENTS 0 "$(tok "$R7_OUT" H1_RUN2_ESCALATE_COMMENTS)"
  finish
  ;;

*)
  echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7>" >&2
  exit 2
  ;;
esac
