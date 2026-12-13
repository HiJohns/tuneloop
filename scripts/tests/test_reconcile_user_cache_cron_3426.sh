#!/usr/bin/env bash
# #3426 证据/回归测试：把 #3257 的关系角色只读巡检接线到夜报运行器**对账之前**。
#
# 覆盖：
#   R1 巡检 clean → PATROL=OK + 两 token 0，且调用顺序 patrol → reconcile（只读、无 --apply）
#   R2 巡检非法 → PATROL=FAIL + 正文逐字含两 token 实际值 + 继续对账 + 同日只建一单
#      （子例：建单失败 → 非零退出且归档已写；dry-run → 零写入零 gh 调用）
#   R3 巡检 exit 2 / token 缺失 → PATROL=ERROR + 显式告警 + 不执行对账 + exit 2
#   R4 IAM 连接前置未声明 → PATROL=SKIPPED（token 为 unknown，不是 0）+ 零 gh 调用
#   R5 既有夹具逐字未改且复跑全绿（2625 r1/r2、2631 h1、3263 r1）
#   R6 运维文档口径同步（静态断言）
#
# 全离线：fake gh（记录调用 / 可注入失败码）、fake reconcile（零差异 token）、
# 沙箱 HOME + XDG_STATE_HOME、内联 TSV fixture。绝不发真实 Issue、绝不读真实库。
#
# 用法：
#   bash scripts/tests/test_reconcile_user_cache_cron_3426.sh r1
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO" || exit 2

ISSUE=3426
RUNNER="scripts/reconcile-user-cache-cron.sh"
HARNESS_2625="scripts/tests/test_reconcile_user_cache_cron_2625.sh"
HARNESS_2631="scripts/tests/test_reconcile_user_cache_cron_2631.sh"
HARNESS_3263="scripts/tests/test_reconcile_user_cache_cron_3263.sh"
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
count_fixed() { # file fixed-string -> 出现行数（无匹配为 0）
  grep -Fxc -- "$2" "$1" 2>/dev/null | tr -d ' ' || true
}
count_lines() { # file pattern -> 出现行数（无匹配为 0）
  grep -cE "$2" "$1" 2>/dev/null | tr -d ' ' || true
}
has() { # file pattern -> 1 命中 / 0 未命中
  if grep -qE "$2" "$1" 2>/dev/null; then echo 1; else echo 0; fi
}
count_sub() { # file fixed-substring -> 出现次数（无匹配为 0）
  grep -Fc -- "$2" "$1" 2>/dev/null | tr -d ' ' || true
}
count_gh_create() { # title-fragment -> 带该片段的 issue create 调用数
  grep -F 'issue create' "$GH_LOG" 2>/dev/null | grep -Fc -- "$1" 2>/dev/null | tr -d ' ' || true
}
latest_create_body() { ls -1t "$GH_BODY_DIR"/create-*.md 2>/dev/null | head -n 1; }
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

mkdir -p "$TMP/fakebin" "$TMP/home" "$TMP/state" "$TMP/fixtures" "$TMP/fake-patrol"
SANDBOX_HOME="$TMP/home"
SANDBOX_STATE="$TMP/state"
GH_LOG="$TMP/gh.log"
GH_BODY_DIR="$TMP/gh-bodies"
ORDER_LOG="$TMP/order.log"
PATROL_ARGS_LOG="$TMP/patrol-args.log"
mkdir -p "$GH_BODY_DIR"
: > "$GH_LOG"
: > "$ORDER_LOG"
: > "$PATROL_ARGS_LOG"
ARCHIVE_DIR="$SANDBOX_STATE/tuneloop/reconcile"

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
    body=""; prev=""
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
    exit 0
    ;;
esac
exit 0
FAKEGH
chmod +x "$TMP/fakebin/gh"

# fake 对账：零差异，token 集与生产工具同形（含 PLATFORM_ADMIN）。
cat > "$TMP/fake-reconcile.sh" <<'FAKERECON'
#!/usr/bin/env bash
printf 'reconcile\n' >> "${ORDER_LOG:-/dev/null}"
tokens='{"RECONCILE_DATE":"fixture","RECONCILE_SOURCE":"fixture","USERS_LOCAL":"10","USERS_IAM_ACTIVE":"10","TENANT_MISMATCH":"0","ORG_MISMATCH":"0","NIL_UUID":"0","MISSING_LOCAL":"0","ORPHAN_LOCAL":"0","ROLE_MISMATCH":"0","ROLE_UNVERIFIED":"0","CONTEXT_AMBIGUOUS":"0","MEMBER_ONLY":"0","PLATFORM_ADMIN":"0","IAM_MISSING":"0","ORG_UNRESOLVED":"0","ROLE_REPAIR_SUPPORTED":"0","DB_WRITES":"0"}'
jq -n --argjson t "$tokens" '{tokens:$t, rows:[]}'
FAKERECON
chmod +x "$TMP/fake-reconcile.sh"

# 巡检 wrapper：记录调用参数与顺序，再以真实巡检脚本 + 内联 TSV 执行（零连接）。
cat > "$TMP/patrol-wrapper.sh" <<'WRAPPER'
#!/usr/bin/env bash
printf 'patrol\n' >> "${ORDER_LOG:-/dev/null}"
printf '%s\n' "$*" >> "${PATROL_ARGS_LOG:-/dev/null}"
exec bash "${REPO_DIR}/scripts/check-iam-relation-roles.sh" --iam-fixture "${PATROL_FIXTURE}" "$@"
WRAPPER
chmod +x "$TMP/patrol-wrapper.sh"

# 连接失败形态：巡检 exit 2（psql 缺失 / IAM 连接失败）。
cat > "$TMP/fake-patrol/connect-fail.sh" <<'FAKEFAIL'
#!/usr/bin/env bash
printf 'patrol\n' >> "${ORDER_LOG:-/dev/null}"
printf '%s\n' "$*" >> "${PATROL_ARGS_LOG:-/dev/null}"
echo 'ERROR: iam connection or query failed (BEACONIAM_DB_HOST=127.0.0.1 DB=fixture)' >&2
exit 2
FAKEFAIL
chmod +x "$TMP/fake-patrol/connect-fail.sh"

# 版本漂移形态：exit 0 但不打印任何计数 token。
cat > "$TMP/fake-patrol/no-tokens.sh" <<'FAKENOTOK'
#!/usr/bin/env bash
printf 'patrol\n' >> "${ORDER_LOG:-/dev/null}"
printf '%s\n' "$*" >> "${PATROL_ARGS_LOG:-/dev/null}"
echo "SCAN_SOURCE=fixture"
echo "RESULT: PASS"
exit 0
FAKENOTOK
chmod +x "$TMP/fake-patrol/no-tokens.sh"

# clean TSV：全部合法关系角色（6 列：user org role fn is_active org_parent）。
cat > "$TMP/fixtures/iam-clean.tsv" <<'CLEAN'
u-1	org-1	STAFF	site_member	1	
u-2	org-1	STAFF	repair_technician,merchant_staff	1	
u-3	org-1	ADMIN	merchant_admin	1	
CLEAN

# dirty TSV：5 行非法关系角色（3 种取值）+ 1 行 member 带 repair_technician。
cat > "$TMP/fixtures/iam-dirty.tsv" <<'DIRTY'
u-1	org-1	STAFF	site_member	1	
u-2	org-1	repair_technician	repair_technician	1	
u-3	org-1	repair_technician	repair_technician	1	
u-4	org-1	repair_technician	repair_technician	1	
u-5	org-1	staff	site_member	1	
u-6	org-1	site_member	site_member	1	
u-7	org-1	member	repair_technician	1	
u-8	org-1	member	merchant_staff	0	
DIRTY

run_runner() { # outfile patrol-bin args...
  local out="$1" pbin="$2"; shift 2
  HOME="$SANDBOX_HOME" XDG_STATE_HOME="$SANDBOX_STATE" \
  PATH="$TMP/fakebin:$PATH" GH_LOG="$GH_LOG" GH_BODY_DIR="$GH_BODY_DIR" \
  ORDER_LOG="$ORDER_LOG" PATROL_ARGS_LOG="$PATROL_ARGS_LOG" REPO_DIR="$REPO" \
  GH_BIN="$TMP/fakebin/gh" RECONCILE_BIN="$TMP/fake-reconcile.sh" \
  PATROL_BIN="$pbin" PATROL_FIXTURE="${PATROL_FIXTURE:-$TMP/fixtures/iam-clean.tsv}" \
  BEACONIAM_DB_NAME="beaconiam_x" TUNELOOP_DB_NAME="tuneloop_x" \
  BEACONIAM_DB_HOST="${RUN_IAM_HOST-127.0.0.1}" \
  BEACONIAM_DB_USER="${RUN_IAM_USER-u}" \
  FAKE_GH_LIST_JSON="${FAKE_GH_LIST_JSON:-[]}" \
  FAKE_GH_CREATE_NUMBER="${FAKE_GH_CREATE_NUMBER:-777}" \
  FAKE_GH_CREATE_RC="${FAKE_GH_CREATE_RC:-0}" \
  bash "$RUNNER" "$@" > "$out" 2>&1
  printf '%s' "$?"
}

# R4 专用：不注入 PATROL_BIN，并从环境里剔除 IAM 连接前置（模拟既有夹具的 env）。
run_runner_no_patrol() { # outfile args...
  local out="$1"; shift
  env -u PATROL_BIN -u BEACONIAM_DB_HOST -u BEACONIAM_DB_USER \
  HOME="$SANDBOX_HOME" XDG_STATE_HOME="$SANDBOX_STATE" \
  PATH="$TMP/fakebin:$PATH" GH_LOG="$GH_LOG" GH_BODY_DIR="$GH_BODY_DIR" \
  ORDER_LOG="$ORDER_LOG" PATROL_ARGS_LOG="$PATROL_ARGS_LOG" \
  GH_BIN="$TMP/fakebin/gh" RECONCILE_BIN="$TMP/fake-reconcile.sh" \
  BEACONIAM_DB_NAME="beaconiam_x" TUNELOOP_DB_NAME="tuneloop_x" \
  FAKE_GH_LIST_JSON="${FAKE_GH_LIST_JSON:-[]}" \
  FAKE_GH_CREATE_NUMBER="${FAKE_GH_CREATE_NUMBER:-777}" \
  FAKE_GH_CREATE_RC="${FAKE_GH_CREATE_RC:-0}" \
  bash "$RUNNER" "$@" > "$out" 2>&1
  printf '%s' "$?"
}

order_log() { tr '\n' ',' < "$ORDER_LOG" 2>/dev/null | sed 's/,$//'; }
reset_case() { : > "$GH_LOG"; : > "$ORDER_LOG"; : > "$PATROL_ARGS_LOG"; rm -f "$GH_BODY_DIR"/*.md; }

case "$ROW" in
r1)
  # R1：巡检 clean（真实脚本 + clean TSV）→ OK + 两 token 0，顺序 patrol → reconcile，零 gh 调用。
  reset_case
  R1_OUT="$TMP/r1-patrol-clean.txt"
  R1_RC="$(PATROL_FIXTURE="$TMP/fixtures/iam-clean.tsv" run_runner "$R1_OUT" "$TMP/patrol-wrapper.sh" --date 2027-05-01)"
  sed 's/^/  /' "$R1_OUT"
  expect R1_RUNNER_EXIT 0 "$R1_RC"
  expect R1_ORDER patrol,reconcile "$(order_log)"
  expect R1_PATROL OK "$(tok "$R1_OUT" PATROL)"
  expect R1_ILLEGAL 0 "$(tok "$R1_OUT" ILLEGAL_RELATION_ROLES)"
  expect R1_TECH 0 "$(tok "$R1_OUT" TECH_MEMBER_RELATIONS)"
  expect R1_PATROL_RC 0 "$(tok "$R1_OUT" PATROL_RC)"
  expect R1_PATROL_ARGS_EXPECT_NONE 1 "$(count_fixed "$PATROL_ARGS_LOG" '--expect-none')"
  expect R1_PATROL_ARGS_HAS_APPLY 0 "$(count_sub "$PATROL_ARGS_LOG" '--apply')"
  expect R1_GH_CALLS 0 "$(tok "$R1_OUT" GH_CALLS)"
  expect R1_ARCHIVE_PATROL_OK 1 "$(count_fixed "$ARCHIVE_DIR/2027-05-01.txt" 'PATROL=OK')"
  finish
  ;;

r2)
  # R2：巡检非法（真实脚本 + dirty TSV）→ FAIL + 正文两 token 各恰一处 + 对账继续 + 同日一单。
  reset_case
  R2_OUT="$TMP/r2-patrol-violation.txt"
  R2_RC="$(PATROL_FIXTURE="$TMP/fixtures/iam-dirty.tsv" run_runner "$R2_OUT" "$TMP/patrol-wrapper.sh" --date 2027-05-02)"
  sed 's/^/  /' "$R2_OUT"
  expect R2_RUNNER_EXIT 0 "$R2_RC"
  expect R2_ORDER patrol,reconcile "$(order_log)"
  expect R2_PATROL FAIL "$(tok "$R2_OUT" PATROL)"
  expect R2_ILLEGAL 5 "$(tok "$R2_OUT" ILLEGAL_RELATION_ROLES)"
  expect R2_TECH 1 "$(tok "$R2_OUT" TECH_MEMBER_RELATIONS)"
  BODY="$(latest_create_body)"
  expect R2_ALERT_BODY_PRESENT 1 "$([ -n "$BODY" ] && echo 1 || echo 0)"
  expect R2_BODY_ILLEGAL 1 "$(count_fixed "$BODY" 'ILLEGAL_RELATION_ROLES=5')"
  expect R2_BODY_TECH 1 "$(count_fixed "$BODY" 'TECH_MEMBER_RELATIONS=1')"
  expect R2_BODY_PATROL_FAIL 1 "$(count_fixed "$BODY" 'PATROL=FAIL')"
  expect R2_ALERT_TITLE_OK 1 "$(count_gh_create 'IAM 关系角色巡检异常')"
  R2_CREATES_AFTER_FIRST="$(count_gh_create 'IAM 关系角色巡检异常')"
  expect R2_MARKER_WRITTEN 1 "$([ -f "$ARCHIVE_DIR/.2027-05-02.patrol-issue" ] && echo 1 || echo 0)"
  expect R2_ARCHIVE_TOKENS 1 "$(count_fixed "$ARCHIVE_DIR/2027-05-02.txt" 'ILLEGAL_RELATION_ROLES=5')"

  # 同日第二次：marker 优先 → 不再建单。
  R2B_OUT="$TMP/r2-second-run.txt"
  R2B_RC="$(PATROL_FIXTURE="$TMP/fixtures/iam-dirty.tsv" run_runner "$R2B_OUT" "$TMP/patrol-wrapper.sh" --date 2027-05-02)"
  sed 's/^/  /' "$R2B_OUT"
  expect R2_SECOND_EXIT 0 "$R2B_RC"
  expect R2_SECOND_ISSUE_SOURCE local-marker "$(tok "$R2B_OUT" PATROL_ISSUE_SOURCE)"
  R2_CREATES_AFTER_SECOND="$(count_gh_create 'IAM 关系角色巡检异常')"
  expect R2_SECOND_CREATE 0 "$(( ${R2_CREATES_AFTER_SECOND:-0} - ${R2_CREATES_AFTER_FIRST:-0} ))"

  # 子例：告警单建不成 → 显式 flag + exit 2，但归档已写（数据不丢）。
  : > "$GH_LOG"; rm -f "$GH_BODY_DIR"/*.md
  R2C_OUT="$TMP/r2-alert-create-fail.txt"
  R2C_RC="$(FAKE_GH_CREATE_RC=1 PATROL_FIXTURE="$TMP/fixtures/iam-dirty.tsv" \
    run_runner "$R2C_OUT" "$TMP/patrol-wrapper.sh" --date 2027-05-03)"
  sed 's/^/  /' "$R2C_OUT"
  expect R2_ALERT_FAIL_EXIT 2 "$R2C_RC"
  expect R2_ALERT_FAIL_FLAG 1 "$(tok "$R2C_OUT" PATROL_ISSUE_CREATE_FAILED)"
  expect R2_ALERT_FAIL_NO_PASS 0 "$(grep -c '^RESULT: PASS' "$R2C_OUT" | tr -d ' ')"
  expect R2_ALERT_FAIL_ARCHIVED 1 "$([ -f "$ARCHIVE_DIR/2027-05-03.txt" ] && echo 1 || echo 0)"

  # 子例：dry-run → 巡检照跑（只读），零 gh 调用、零写入。
  : > "$GH_LOG"; : > "$ORDER_LOG"
  R2D_OUT="$TMP/r2-dry-run.txt"
  R2D_RC="$(PATROL_FIXTURE="$TMP/fixtures/iam-dirty.tsv" \
    run_runner "$R2D_OUT" "$TMP/patrol-wrapper.sh" --date 2027-05-04 --dry-run)"
  sed 's/^/  /' "$R2D_OUT"
  expect R2_DRY_EXIT 0 "$R2D_RC"
  expect R2_DRY_ORDER patrol,reconcile "$(order_log)"
  expect R2_DRY_GH_CALLS 0 "$(tok "$R2D_OUT" GH_CALLS)"
  expect R2_DRY_FILES 0 "$(tok "$R2D_OUT" FILES_WRITTEN)"
  expect R2_DRY_ACTION 1 "$(has "$R2D_OUT" 'DRY_RUN_ACTION=create-issue title=\[Ops\] IAM 关系角色巡检异常')"
  expect R2_DRY_NO_ARCHIVE 1 "$([ ! -f "$ARCHIVE_DIR/2027-05-04.txt" ] && echo 1 || echo 0)"
  finish
  ;;

r3)
  # R3：巡检 exit 2 → ERROR + 告警 + 不执行对账 + exit 2（不打印 PASS / 不冒充 0）。
  reset_case
  R3_OUT="$TMP/r3-connect-fail.txt"
  R3_RC="$(run_runner "$R3_OUT" "$TMP/fake-patrol/connect-fail.sh" --date 2027-05-05)"
  sed 's/^/  /' "$R3_OUT"
  expect R3_RUNNER_EXIT 2 "$R3_RC"
  expect R3_PATROL ERROR "$(tok "$R3_OUT" PATROL)"
  expect R3_PATROL_RC 2 "$(tok "$R3_OUT" PATROL_RC)"
  expect R3_DIFFS_UNKNOWN unknown "$(tok "$R3_OUT" DIFFS)"
  expect R3_RECONCILE_SKIPPED 1 "$([ "$(order_log)" = "patrol" ] && echo 1 || echo 0)"
  expect R3_ILLEGAL unknown "$(tok "$R3_OUT" ILLEGAL_RELATION_ROLES)"
  expect R3_TECH unknown "$(tok "$R3_OUT" TECH_MEMBER_RELATIONS)"
  BODY="$(latest_create_body)"
  expect R3_BODY_PRESENT 1 "$([ -n "$BODY" ] && echo 1 || echo 0)"
  expect R3_BODY_HAS_ERROR 1 "$(count_fixed "$BODY" 'PATROL=ERROR')"
  expect R3_BODY_HAS_RC 1 "$(count_fixed "$BODY" 'PATROL_RC=2')"
  expect R3_BODY_HAS_RAW 1 "$(has "$BODY" 'ERROR: iam connection or query failed')"
  expect R3_NO_PASS 0 "$(grep -c '^RESULT: PASS' "$R3_OUT" | tr -d ' ')"

  # 子例：exit 0 但 token 缺失（版本漂移）→ 仍 fail-closed（ERROR + exit 2）。
  : > "$ORDER_LOG"; : > "$GH_LOG"; rm -f "$GH_BODY_DIR"/*.md
  R3B_OUT="$TMP/r3-missing-token.txt"
  R3B_RC="$(run_runner "$R3B_OUT" "$TMP/fake-patrol/no-tokens.sh" --date 2027-05-06)"
  sed 's/^/  /' "$R3B_OUT"
  expect R3_MISSING_TOKEN_EXIT 2 "$R3B_RC"
  expect R3_MISSING_TOKEN_PATROL ERROR "$(tok "$R3B_OUT" PATROL)"
  expect R3_MISSING_TOKEN_UNKNOWN unknown "$(tok "$R3B_OUT" ILLEGAL_RELATION_ROLES)"
  expect R3_MISSING_TOKEN_SKIPPED 1 "$([ "$(order_log)" = "patrol" ] && echo 1 || echo 0)"
  finish
  ;;

r4)
  # R4：IAM 连接前置未声明且未注入 PATROL_BIN → SKIPPED（token unknown，绝不冒充 0），零 gh 调用。
  reset_case
  R4_OUT="$TMP/r4-patrol-skip.txt"
  R4_RC="$(run_runner_no_patrol "$R4_OUT" --date 2027-05-07)"
  sed 's/^/  /' "$R4_OUT"
  expect R4_RUNNER_EXIT 0 "$R4_RC"
  expect R4_PATROL SKIPPED "$(tok "$R4_OUT" PATROL)"
  expect R4_SKIP_REASON iam_env_missing "$(tok "$R4_OUT" PATROL_SKIP_REASON)"
  expect R4_ILLEGAL unknown "$(tok "$R4_OUT" ILLEGAL_RELATION_ROLES)"
  expect R4_TECH unknown "$(tok "$R4_OUT" TECH_MEMBER_RELATIONS)"
  expect R4_ORDER reconcile "$(order_log)"
  expect R4_GH_CALLS 0 "$(tok "$R4_OUT" GH_CALLS)"
  expect R4_NOT_ZERO 1 "$([ "$(has "$R4_OUT" '^ILLEGAL_RELATION_ROLES=0$')" = "0" ] && [ "$(has "$R4_OUT" '^TECH_MEMBER_RELATIONS=0$')" = "0" ] && echo 1 || echo 0)"
  finish
  ;;

r5)
  # R5：冻结夹具逐字未改 + 既有 4 个分支复跑全绿。
  # 锚点优先 origin/issue-2625（#2631 regress 的基线分支）；该 ref 在本机可能未被
  # fetch（浅 refspec），退回到 origin/main —— 本单 claim base 即在 main 历史内，
  # 且该文件在 HEAD..origin/main 无变更，语义等价。锚点写入产物便于审计复核。
  R5_ANCHOR="origin/issue-2625"
  if ! git rev-parse --verify -q "$R5_ANCHOR" >/dev/null 2>&1; then
    R5_ANCHOR="origin/main"
  fi
  echo "R5_BASE_REF=$R5_ANCHOR"
  if git diff --quiet "$R5_ANCHOR" -- "$HARNESS_2625" 2>/dev/null; then
    echo "R5_HARNESS_2625_UNCHANGED=1"
  else
    echo "R5_HARNESS_2625_UNCHANGED=0"
    FAILED=1
  fi
  for spec in "2625:r1:R5_2625_R1_EXIT" "2625:r2:R5_2625_R2_EXIT" "2631:h1:R5_2631_H1_EXIT" "3263:r1:R5_3263_R1_EXIT"; do
    h="${spec%%:*}"; rest="${spec#*:}"; r="${rest%%:*}"; name="${rest#*:}"
    LOG="$TMP/r5-$h-$r.txt"
    bash "scripts/tests/test_reconcile_user_cache_cron_$h.sh" "$r" > "$LOG" 2>&1
    rc=$?
    if [ "$rc" = "0" ]; then
      printf '%s=%s\n' "$name" 0
    else
      printf '%s=%s\n' "$name" "$rc"
      FAILED=1
      sed 's/^/  /' "$LOG"
    fi
  done
  finish
  ;;

r6)
  # R6：文档口径（静态断言）——先巡检的接线说明、四态分支行、四 token、marker、PATROL_BIN，
  # 且 #3263 断言的既有字符串未被删除。
  expect R6_DOC_PATROL_WIRING 1 "$([ "$(has "$DOC" 'check-iam-relation-roles')" = "1" ] && [ "$(has "$DOC" '在对账前先跑')" = "1" ] && echo 1 || echo 0)"
  _branch_rows=0
  for st in OK FAIL ERROR SKIPPED; do
    if grep -qE "^\| \`?$st\`? \|" "$DOC" 2>/dev/null; then _branch_rows=$((_branch_rows + 1)); fi
  done
  echo "R6_DOC_BRANCH_STATES=$_branch_rows"
  expect R6_DOC_BRANCH_ROWS 4 "$_branch_rows"
  expect R6_DOC_TOKENS 1 "$([ "$(has "$DOC" 'PATROL_RC')" = "1" ] && [ "$(has "$DOC" 'PATROL_SKIP_REASON')" = "1" ] && [ "$(has "$DOC" 'ILLEGAL_RELATION_ROLES')" = "1" ] && [ "$(has "$DOC" 'TECH_MEMBER_RELATIONS')" = "1" ] && echo 1 || echo 0)"
  expect R6_DOC_MARKER 1 "$(has "$DOC" '\.patrol-issue')"
  expect R6_DOC_ENV_KNOB 1 "$(has "$DOC" 'PATROL_BIN')"
  expect R6_DOC_3263_STRINGS_KEPT 1 "$([ "$(has "$DOC" '调度报表已并入')" = "1" ] && [ "$(has "$DOC" 'PLATFORM_ADMIN_MISSING')" = "1" ] && [ "$(has "$DOC" '沿用\*\*同一个 token 集\*\*')" = "1" ] && echo 1 || echo 0)"
  finish
  ;;

*)
  echo "usage: $0 <r1|r2|r3|r4|r5|r6>" >&2
  exit 2
  ;;
esac
