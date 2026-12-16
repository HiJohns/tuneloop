#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3241.sh — evidence runner for #3241
#   乐器 by-ID 写路径（PUT / DELETE 单条 + 批量 DELETE）按**可见范围**隔离：
#   网点域员工限本网点（全部 site_members）、商户管理员限本商户子树、
#   解析不到范围的员工域令牌 fail-closed；跨租户仍是 404（不泄露存在性）。
#
# 用法：bash scripts/verify-3241.sh <r1..r8|selfcheck>
#   r1  docs/evidence/3241/R1-update-site-scope.txt   更新按可见范围（本网点/多网点/跨网点 403）
#   r2  docs/evidence/3241/R2-delete-site-scope.txt   删除（单条 + 批量）按可见范围
#   r3  docs/evidence/3241/R3-tenant-isolation.txt    跨租户仍 404（不得变 403）
#   r4  docs/evidence/3241/R4-merchant-subtree.txt    商户子树（httptest IAM 组织树）
#   r5  docs/evidence/3241/R5-fail-closed.txt         解析不到范围 → 403（写路径 fail-closed）
#   r6  docs/evidence/3241/R6-docs.txt                文档契约（api.md / permissions.md）
#   r7  docs/evidence/3241/R7-regression.txt          回归面三组 selector + build + 编译冒烟
#   r8  docs/evidence/3241/R8-ascii-gate.txt          归属化文案闸（branch − base 键集差）
#
# 约定（#3046 / #3241 D8/D12）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 测试库默认一次性实例 127.0.0.1:15433 / tuneloop_test_3241（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁只包命令本身）。
#   * 回显全量套件被禁止（P20）：只跑 `-run` 定向用例 / 编译冒烟（`-run '^$'`）。
#   * 合同对账是全套（r1..r8 产物齐备）后才全绿：首遍生成全部产物，第二遍全绿。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="f04926b190eca20e70debcc93dab460a144f9dfd"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|selfcheck) ;;
  *)
    sed -n '3,25p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3241
OUT_DIR="$REPO/docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" "$REPO/tmp"

if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3241}"
# 不导出 IAM_NAMESPACE / IAM_SECRET：R4 的假 IAM 路径由用例内的 httptest 服务 +
# SetIAMInternalURLForTesting 提供，导出会改写可见范围（与 #2849 口径一致）。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3241}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$TMPDIR" "$GOCACHE"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null || {
  echo "FATAL: FIX_REF=$FIX_SHA 不是 HEAD($HEAD_SHA) 的祖先" >&2
  exit 2
}
prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"

RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; RC=1; }

expect_token() { # KEY EXPECTED
  local key=$1 want=$2 got
  got="$(grep -E "^${key}=" "$LOG" | tail -1 | cut -d= -f2-)"
  if [ "$got" != "$want" ]; then
    fail "${key}=${got:-<missing>} (want $want)"
  fi
}

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

# go_case <pkg> <run-regex> <raw-log> —— 定向用例（-v 以取 token），返回测试退出码
go_case() {
  local pkg=$1 pattern=$2 raw=$3
  ( cd "$REPO/backend" && heavy go test "$pkg" -count=1 -v -run "$pattern" ) > "$raw" 2>&1
}

finish() { # artifact-basename
  local art="$OUT_DIR/$1" body="$WORK/artifact.body" lib_rc=0 provline
  provline="$(prov)" || { echo "ERROR: provenance failed (FIX_REF=$FIX_SHA)" >&2; exit 2; }
  { printf '%s\n' "$provline"; printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"; cat "$LOG"; } > "$body"
  if [ "$RC" = "0" ]; then
    verify_lib_finish "$ISSUE" >> "$body" 2>&1
    lib_rc=$?
  else
    printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$body"
    verify_lib_result fail >> "$body"
    lib_rc=1
  fi
  # 唯一写入点：先算好全部内容，最后一次覆盖写入。
  cat "$body" > "$art"
  exec 1>/dev/null 2>/dev/null
  if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
    return 1
  fi
  return 0
}

case "$MODE" in

r1)
  raw="$WORK/r1.log"
  go_case ./handlers 'TestInstrumentWriteScope3241/update$' "$raw"
  test_rc=$?
  grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
  note "R1_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "更新可见范围用例未通过（见 R1_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token R1_TEST_EXIT 0
  expect_token UP_OWN_HTTP 200
  expect_token UP_OWN_APPLIED 1
  expect_token UP_MULTI_SITE_HTTP 200
  expect_token UP_MULTI_SITE_SECOND_HTTP 200
  expect_token UP_OTHER_SITE_ADMIN_HTTP 403
  expect_token UP_OTHER_SITE_STAFF_HTTP 403
  expect_token UP_OTHER_SITE_DESC_UNCHANGED 1
  finish "R1-update-site-scope.txt" || exit 1
  ;;

r2)
  raw="$WORK/r2.log"
  go_case ./handlers 'TestInstrumentWriteScope3241/delete$' "$raw"
  test_rc=$?
  grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
  note "R2_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "删除可见范围用例未通过（见 R2_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token R2_TEST_EXIT 0
  expect_token DEL_OWN_HTTP 200
  expect_token DEL_OWN_GONE 1
  expect_token DEL_OTHER_SITE_HTTP 403
  expect_token DEL_OTHER_SITE_KEPT 1
  expect_token BDEL_DELETED_OWN 1
  expect_token BDEL_FAILED_OTHER 1
  expect_token BDEL_OTHER_KEPT 1
  expect_token BDEL_REASON_AD 1
  finish "R2-delete-site-scope.txt" || exit 1
  ;;

r3)
  raw="$WORK/r3.log"
  go_case ./handlers 'TestInstrumentWriteScope3241/tenant-isolation$' "$raw"
  test_rc=$?
  grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
  note "R3_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "跨租户用例未通过（见 R3_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token R3_TEST_EXIT 0
  expect_token XT_UPDATE_HTTP 404
  expect_token XT_UPDATE_DESC_UNCHANGED 1
  expect_token XT_DELETE_HTTP 404
  expect_token XT_DELETE_KEPT 1
  finish "R3-tenant-isolation.txt" || exit 1
  ;;

r4)
  raw="$WORK/r4.log"
  go_case ./handlers 'TestInstrumentWriteScope3241/merchant-subtree$' "$raw"
  test_rc=$?
  grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
  note "R4_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "商户子树用例未通过（见 R4_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token R4_TEST_EXIT 0
  expect_token MA_SUBTREE_UPDATE_HTTP 200
  expect_token MA_SUBTREE_DELETE_HTTP 200
  expect_token MS_ROOT_UPDATE_HTTP 200
  expect_token MA_OUTSIDE_HTTP 403
  expect_token MA_OUTSIDE_DESC_UNCHANGED 1
  finish "R4-merchant-subtree.txt" || exit 1
  ;;

r5)
  raw="$WORK/r5.log"
  go_case ./handlers 'TestInstrumentWriteScope3241/fail-closed$' "$raw"
  test_rc=$?
  grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
  note "R5_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "fail-closed 用例未通过（见 R5_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token R5_TEST_EXIT 0
  expect_token NS_UPDATE_HTTP 403
  expect_token NS_DELETE_HTTP 403
  expect_token NS_DESC_UNCHANGED 1
  finish "R5-fail-closed.txt" || exit 1
  ;;

r6)
  API_DOC="$REPO/docs/spec/api/api.md"
  PERM_DOC="$REPO/docs/spec/permissions.md"
  for f in "$API_DOC" "$PERM_DOC"; do
    [ -r "$f" ] || fail "文档缺失：$f"
  done

  # section_block <file> <heading-regex> —— 从命中行到下一个 {3,4} 级标题
  section_block() {
    local file=$1 heading=$2 start
    start="$(grep -nE "$heading" "$file" 2>/dev/null | head -1 | cut -d: -f1)"
    [ -n "$start" ] || return 0
    awk -v s="$start" 'NR >= s { if (NR > s && /^#{3,4} /) exit; print }' "$file"
  }

  put_block="$(section_block "$API_DOC" '^### 5\.5\.2 ')"
  delete_block="$(section_block "$API_DOC" '^#### 5\.7\.4 ')"
  bdel_block="$(section_block "$API_DOC" '^#### 5\.7\.5 ')"
  perm_block="$(section_block "$PERM_DOC" '^### 3\.2\.1 ')"

  doc_put_403=0
  if printf '%s\n' "$put_block" | grep -q '40300' \
    && printf '%s\n' "$put_block" | grep -q '无权操作该乐器：超出当前账号的数据范围'; then
    doc_put_403=1
  fi
  doc_delete_403=0
  if printf '%s\n' "$delete_block" | grep -qE '^\| 40300 \|'; then
    doc_delete_403=1
  fi
  doc_bdel_reason=0
  if printf '%s\n' "$bdel_block" | grep -q 'access denied'; then
    doc_bdel_reason=1
  fi
  doc_scope=0
  if printf '%s\n' "$put_block" | grep -q '数据范围' \
    && printf '%s\n' "$perm_block" | grep -q '403 / 40300'; then
    doc_scope=1
  fi

  contradiction=0
  stale_hits="$(grep -nE '仅 tenant 作用域|仅按租户作用域|无组织级隔离' "$API_DOC" "$PERM_DOC" 2>/dev/null || true)"
  if [ -n "$stale_hits" ]; then
    printf '%s\n' "$stale_hits" >> "$LOG"
    contradiction="$(printf '%s\n' "$stale_hits" | grep -c . || true)"
  fi

  note "DOC_PUT_403_ROW=$doc_put_403"
  note "DOC_DELETE_403_ROW=$doc_delete_403"
  note "DOC_BDEL_REASON_ROW=$doc_bdel_reason"
  note "DOC_SCOPE_STATEMENT=$doc_scope"
  note "DOC_CONTRADICTION=$contradiction"

  expect_token DOC_PUT_403_ROW 1
  expect_token DOC_DELETE_403_ROW 1
  expect_token DOC_BDEL_REASON_ROW 1
  expect_token DOC_SCOPE_STATEMENT 1
  expect_token DOC_CONTRADICTION 0
  finish "R6-docs.txt" || exit 1
  ;;

r7)
  SCOPE_SEL='^TestInstrumentWriteScope3241$'
  CRUD_SEL='^(TestInstrumentCRUD|TestUpdateInstrument|TestUpdateInstrumentPricingField|TestBatchDeleteInstruments|TestInstrumentsWrite_ExplicitScope_2276|TestOrdersInstrumentsDelete_ExplicitScope_2261|TestUpdateInstrumentExplicitZeroDeposit_2444|TestCreateInstrumentExplicitZeroDeposit_2444|TestUpdateInstrumentPricingClearsOverride3198|TestUpdateInstrumentUnmentionedOverrideKept3198|TestUpdateInstrumentBaseRateAndDepositClearsOverride3198|TestUpdateInstrumentPricingReadPathParity3198|TestDepositTiers_2321_RejectsReducedAboveFull)$'
  BIND_SEL='^(TestBindScoped2883Callsites|TestBindMigration2878)'

  go_case ./handlers "$SCOPE_SEL" "$WORK/r7-scope.log"
  scope_rc=$?
  note "R7_SCOPE_EXIT=$scope_rc"
  [ "$scope_rc" = "0" ] || { fail "本单定向用例未通过（见 R7_SCOPE_EXIT）"; tail -40 "$WORK/r7-scope.log" >> "$LOG"; }
  note "REG_SCOPE_SUITE_EXIT=$scope_rc"

  go_case ./handlers "$CRUD_SEL" "$WORK/r7-crud.log"
  crud_rc=$?
  note "R7_CRUD_EXIT=$crud_rc"
  [ "$crud_rc" = "0" ] || { fail "更新/删除用例族未通过（见 R7_CRUD_EXIT）"; tail -60 "$WORK/r7-crud.log" >> "$LOG"; }
  note "REG_CRUD_SUITE_EXIT=$crud_rc"

  go_case ./handlers "$BIND_SEL" "$WORK/r7-bind.log"
  bind_rc=$?
  note "R7_BIND_EXIT=$bind_rc"
  [ "$bind_rc" = "0" ] || { fail "绑定错误面用例族未通过（见 R7_BIND_EXIT）"; tail -60 "$WORK/r7-bind.log" >> "$LOG"; }
  note "REG_BIND_SUITE_EXIT=$bind_rc"

  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/r7-build.log" 2>&1
  build_rc=$?
  tail -20 "$WORK/r7-build.log" >> "$LOG"
  note "R7_BUILD_EXIT=$build_rc"
  [ "$build_rc" = "0" ] || fail "go build ./... 未通过"
  note "BUILD_EXIT=$build_rc"

  ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 -timeout 10m ) > "$WORK/r7-compile.log" 2>&1
  compile_rc=$?
  tail -20 "$WORK/r7-compile.log" >> "$LOG"
  note "R7_COMPILE_SMOKE_EXIT=$compile_rc"
  [ "$compile_rc" = "0" ] || fail "编译冒烟 go test ./... -run '^\\$' 未通过"
  note "COMPILE_SMOKE_EXIT=$compile_rc"

  expect_token REG_SCOPE_SUITE_EXIT 0
  expect_token REG_CRUD_SUITE_EXIT 0
  expect_token REG_BIND_SUITE_EXIT 0
  expect_token BUILD_EXIT 0
  expect_token COMPILE_SMOKE_EXIT 0
  finish "R7-regression.txt" || exit 1
  ;;

r8)
  # 归属化文案闸（D12）：本单归属增量 = branch 键集 − base（修前树）键集。
  base_ref="${BASE_REF:-}"
  [ -n "$base_ref" ] || base_ref="$(jq -r '.base_sha // empty' "$OUT_DIR/claim-base.json" 2>/dev/null || true)"
  [ -n "$base_ref" ] || base_ref="origin/develop"
  if ! git rev-parse --verify "$base_ref^{commit}" >/dev/null 2>&1; then
    echo "ERROR: base ref not resolvable: $base_ref" >&2
    exit 2
  fi
  base_sha="$(git rev-parse "$base_ref^{commit}")"
  note "BASE_REF=$base_ref"
  note "BASE_SHA=$base_sha"

  # ① 当前工作树扫描（清掉外部覆盖，避免环境变量污染）
  branch_log="$WORK/r8-branch.log"
  ( unset ASCII_SCAN_ROOT ASCII_BASELINE ASCII_EXPR_BASELINE
    bash scripts/scan-ascii-messages.sh --check ) > "$branch_log" 2>&1
  br_rc=$?
  note "# ASCII raw_branch rc=$br_rc $(grep -E '^(NEW_ASCII|NEW_EXPR|PARSE_ERROR)=' "$branch_log" | paste -sd' ' -)"
  case "$br_rc" in
    0|1) ;;
    *) echo "ERROR: branch ascii scan unavailable (rc=$br_rc)" >&2; exit 2 ;;
  esac

  # ② base（修前树）扫描：抽取集与 pre-ready P22 相同
  base_dir="$WORK/r8-base"
  mkdir -p "$base_dir"
  for p in scripts/scan-ascii-messages.sh docs/ops/ascii-message-baseline.txt \
           docs/ops/ascii-message-expr-baseline.txt backend/handlers backend/middleware; do
    if ! git archive "$base_sha" "$p" | tar -x -C "$base_dir"; then
      echo "ERROR: cannot extract $p from $base_sha" >&2
      exit 2
    fi
  done
  base_log="$WORK/r8-base.log"
  ( cd "$base_dir" && unset ASCII_SCAN_ROOT ASCII_BASELINE ASCII_EXPR_BASELINE
    bash scripts/scan-ascii-messages.sh --check ) > "$base_log" 2>&1
  base_rc=$?
  note "# ASCII raw_base $base_ref rc=$base_rc $(grep -E '^(NEW_ASCII|NEW_EXPR|PARSE_ERROR)=' "$base_log" | paste -sd' ' -)"
  case "$base_rc" in
    0|1) ;;
    *) echo "ERROR: base ascii scan unavailable (rc=$base_rc, base=$base_sha)" >&2; exit 2 ;;
  esac
  base_parse="$(sed -n 's/^PARSE_ERROR=//p' "$base_log" | tail -1)"
  if [ "${base_parse:-1}" != "0" ]; then
    echo "ERROR: base ascii scan PARSE_ERROR=${base_parse:-<missing>} (base=$base_sha)" >&2
    exit 2
  fi

  # ③ 键集差（LC_ALL=C，与 P22 的 comm -13 同实现）
  branch_lit="$WORK/r8-branch.lit"
  base_lit="$WORK/r8-base.lit"
  branch_expr="$WORK/r8-branch.expr"
  base_expr="$WORK/r8-base.expr"
  sed -n 's/^NEW_ASCII: //p' "$branch_log" | LC_ALL=C sort -u > "$branch_lit"
  sed -n 's/^NEW_ASCII: //p' "$base_log" | LC_ALL=C sort -u > "$base_lit"
  sed -n 's/^NEW_EXPR: //p' "$branch_log" | LC_ALL=C sort -u > "$branch_expr"
  sed -n 's/^NEW_EXPR: //p' "$base_log" | LC_ALL=C sort -u > "$base_expr"

  literal_new="$(LC_ALL=C comm -13 "$base_lit" "$branch_lit" | grep -c . || true)"
  expr_new="$(LC_ALL=C comm -13 "$base_expr" "$branch_expr" | grep -c . || true)"
  parse_error="$(sed -n 's/^PARSE_ERROR=//p' "$branch_log" | tail -1)"

  if [ "$literal_new" != "0" ]; then
    LC_ALL=C comm -13 "$base_lit" "$branch_lit" | sed 's/^/BRANCH_ONLY_ASCII: /' >> "$LOG"
  fi
  if [ "$expr_new" != "0" ]; then
    LC_ALL=C comm -13 "$base_expr" "$branch_expr" | sed 's/^/BRANCH_ONLY_EXPR: /' >> "$LOG"
  fi

  scan_exit=0
  if [ "${parse_error:-1}" != "0" ]; then
    scan_exit=2
  elif [ "$literal_new" != "0" ] || [ "$expr_new" != "0" ]; then
    scan_exit=1
  fi

  note "ASCII_NEW_LITERAL=$literal_new"
  note "ASCII_NEW_EXPR=$expr_new"
  note "ASCII_PARSE_ERROR=${parse_error:-<missing>}"
  note "ASCII_SCAN_EXIT=$scan_exit"

  expect_token ASCII_NEW_LITERAL 0
  expect_token ASCII_NEW_EXPR 0
  expect_token ASCII_PARSE_ERROR 0
  expect_token ASCII_SCAN_EXIT 0
  finish "R8-ascii-gate.txt" || exit 1
  ;;

esac

exec 1>/dev/null 2>/dev/null
exit 0
