#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3241.sh — evidence runner for #3241
#   乐器 PUT/DELETE 缺少组织级隔离（按 ID 可改同租户其他网点乐器）。
#   修复：列表侧唯一可见性谓词（resolveInstrumentScope）复用到写路径，
#   由 loadInstrumentForWrite 在取数层判定 OK / NotFound / Forbidden。
#
# 用法：bash scripts/verify-3241.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]
#   r1  docs/evidence/3241/R1-update-site-scope.txt
#       PUT 按可见范围：本网点 200 且生效；跨网点（site_admin / site_member）
#       403 且零写库；多网点员工两处均 200。
#   r2  docs/evidence/3241/R2-delete-site-scope.txt
#       DELETE 单条 + 批量：本网点删成功、跨网点 403 / access denied 且行保留。
#   r3  docs/evidence/3241/R3-tenant-isolation.txt
#       跨租户回归：update / delete 仍 404，不泄露存在性。
#   r4  docs/evidence/3241/R4-merchant-subtree.txt
#       商户域：子树可改可删；商户根 org 可改（直属员工 [oid]）；子树外 403。
#   r5  docs/evidence/3241/R5-fail-closed.txt
#       员工域但无 org 无 membership 的异常令牌 → 403 且零写库（fail-closed）。
#   r6  docs/evidence/3241/R6-docs.txt
#       文档契约：api.md §5.5.2 / §5.7.4 的 403 行、§5.7.5 的 access denied 行、
#       permissions.md §3.2.1 的数据范围说明；无残留旧口径。
#   r7  docs/evidence/3241/R7-regression.txt
#       既有用例族回归 + go build ./... + ./... 编译冒烟（-run '^$'）。
#   r8  docs/evidence/3241/R8-ascii-gate.txt
#       归属化文案闸：本单归属增量 = branch `NEW_ASCII` / `NEW_EXPR` 键集 −
#       base ref 键集（与 pre-ready P22 同口径）；修前树已有的基线漂移不计入。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。**兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：
#     生成证据时按 r1→r8 顺序跑完，再跑一遍即可全绿。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）；全套由 pre-ready P5 承担，编译冒烟用 `-run '^$'`。
#
# 测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`）；不可达时 `go test` 直接非 0（禁 skip）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-8]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3241.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3241.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3241
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log -1 --format=%H --grep="^fix(issue-$ISSUE)" 2>/dev/null || true)"
fi
export FIX_REF="${FIX_REF:-HEAD}"

# 一次性测试库（与 #3219/#3204 同口径的 15433 实例），绝不连开发库。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  # 本机 /tmp 是 tmpfs（<1GB），Go 链接会 ENOSPC；构建临时目录落到 $HOME。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY=""

# 生成证据本身会重写已跟踪的 docs/evidence/<N>/* 与 tmp/ —— dirty 只统计**产品代码**
# 改动（与 #3156/#3219 同口径），否则 P4 在 gate 内重跑上一个模式会把下一个模式判成 dirty。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

provenance_line() {
  local sha short
  sha="$(verify_lib_commit)" || return 2
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(repo_dirty)"
}

PROVENANCE="$WORK/provenance.txt"
if ! provenance_line > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout；值必须是整数）。
emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY"; }

# check NAME WANT ACTUAL — 记录一行可读的比对结论（不产生 token）。
check() {
  local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then
    info "OK $name=$got"
    return 0
  fi
  info "MISMATCH $name want=$want got=$got"
  return 1
}

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3241 NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -oE "#3241 ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

MODE_FAIL=0
ARTIFACT=""

# run_go_test <label> <pkg> <run-regex> <logfile> — 计时行已归一化（P4 重跑逐字一致）。
run_go_test() {
  local label="$1" pkg="$2" selector="$3" log="$4" rc
  (
    cd "$REPO/backend" || exit 2
    heavy go test "$pkg" -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL|#3241 ' "$log.clean" \
    | sed -E 's/ \([0-9]+\.[0-9]+s\)$//; s/[[:space:]]+[0-9]+\.[0-9]+s$//' \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -20
  return $rc
}

# assert_tokens <log> <expected token list as NAME=WANT ...> — 记录比对；失败置 MODE_FAIL。
assert_tokens() {
  local log="$1" spec name want got
  shift
  for spec in "$@"; do
    name="${spec%%=*}"
    want="${spec#*=}"
    got="$(pick "$name" "$log")"
    check "$name" "$want" "$got" || MODE_FAIL=1
    emit "$name" "$got" || MODE_FAIL=1
    [ "$got" = "$want" ] || MODE_FAIL=1
  done
}

row_r1() {
  ARTIFACT="$OUT_DIR/R1-update-site-scope.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  test_db_env
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "#3241 R1：PUT 按可见范围（本网点 200 且生效 / 跨网点 403 且零写库 / 多网点均 200）"

  local rc
  run_go_test "UPDATE" ./handlers 'TestInstrumentWriteScope3241/update' "$WORK/r1.log"
  rc=$?
  info "go test ./handlers -run 'TestInstrumentWriteScope3241/update' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  assert_tokens "$WORK/r1.log.clean" \
    UP_OWN_HTTP=200 \
    UP_OWN_APPLIED=1 \
    UP_MULTI_SITE_HTTP=200 \
    UP_MULTI_SITE_SECOND_HTTP=200 \
    UP_OTHER_SITE_ADMIN_HTTP=403 \
    UP_OTHER_SITE_STAFF_HTTP=403 \
    UP_OTHER_SITE_DESC_UNCHANGED=1
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-delete-site-scope.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  test_db_env
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "#3241 R2：DELETE 单条 + 批量按可见范围（跨网点不写库，批量 failed=access denied）"

  local rc
  run_go_test "DELETE" ./handlers 'TestInstrumentWriteScope3241/delete' "$WORK/r2.log"
  rc=$?
  info "go test ./handlers -run 'TestInstrumentWriteScope3241/delete' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  assert_tokens "$WORK/r2.log.clean" \
    DEL_OWN_HTTP=200 \
    DEL_OWN_GONE=1 \
    DEL_OTHER_SITE_HTTP=403 \
    DEL_OTHER_SITE_KEPT=1 \
    BDEL_DELETED_OWN=1 \
    BDEL_FAILED_OTHER=1 \
    BDEL_OTHER_KEPT=1 \
    BDEL_REASON_AD=1
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-tenant-isolation.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  test_db_env
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "#3241 R3：跨租户回归（update/delete 仍 404，不泄露存在性）"

  local rc
  run_go_test "TENANT" ./handlers 'TestInstrumentWriteScope3241/tenant' "$WORK/r3.log"
  rc=$?
  info "go test ./handlers -run 'TestInstrumentWriteScope3241/tenant' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  assert_tokens "$WORK/r3.log.clean" \
    XT_UPDATE_HTTP=404 \
    XT_UPDATE_DESC_UNCHANGED=1 \
    XT_DELETE_HTTP=404 \
    XT_DELETE_KEPT=1
}

row_r4() {
  ARTIFACT="$OUT_DIR/R4-merchant-subtree.txt"
  BODY="$WORK/r4.body"
  : > "$BODY"
  test_db_env
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "#3241 R4：商户域子树（httptest IAM 组织树 M→S1/S2，另 O 不在子树）"

  local rc
  run_go_test "MERCHANT" ./handlers 'TestInstrumentWriteScope3241/merchant' "$WORK/r4.log"
  rc=$?
  info "go test ./handlers -run 'TestInstrumentWriteScope3241/merchant' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  assert_tokens "$WORK/r4.log.clean" \
    MA_SUBTREE_UPDATE_HTTP=200 \
    MA_SUBTREE_DELETE_HTTP=200 \
    MS_ROOT_UPDATE_HTTP=200 \
    MA_OUTSIDE_HTTP=403 \
    MA_OUTSIDE_DESC_UNCHANGED=1
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-fail-closed.txt"
  BODY="$WORK/r5.body"
  : > "$BODY"
  test_db_env
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "#3241 R5：员工域但无可解析范围（oid 空 + 无 site_members）→ 写路径 fail-closed"

  local rc
  run_go_test "NOSCOPE" ./handlers 'TestInstrumentWriteScope3241/noscope' "$WORK/r5.log"
  rc=$?
  info "go test ./handlers -run 'TestInstrumentWriteScope3241/noscope' exit=$rc"
  [ "$rc" = "0" ] || MODE_FAIL=1

  assert_tokens "$WORK/r5.log.clean" \
    NS_UPDATE_HTTP=403 \
    NS_DELETE_HTTP=403 \
    NS_DESC_UNCHANGED=1
}

# section FILE START_RE END_RE — 打印被两个锚点包住的段落（含起止行）。
section() {
  local file="$1" start="$2" end="$3"
  sed -n "/${start}/,/${end}/p" "$file"
}

row_r6() {
  ARTIFACT="$OUT_DIR/R6-docs.txt"
  BODY="$WORK/r6.body"
  : > "$BODY"
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "#3241 R6：文档契约（api.md §5.5.2 / §5.7.4 / §5.7.5 + permissions.md §3.2.1）"

  local api="docs/spec/api/api.md" perm="docs/spec/permissions.md"
  local put_403 delete_403 bdel_reason scope doc_contradiction

  put_403="$(section "$api" '^### 5\.5\.2 ' '^### 5\.6 ' | grep -c '40300' || true)"
  delete_403="$(section "$api" '^#### 5\.7\.4 ' '^#### 5\.7\.5 ' | grep -cE '^\| 40300 \|' || true)"
  bdel_reason="$(section "$api" '^#### 5\.7\.5 ' '^### 5\.8 ' | grep -c 'access denied' || true)"

  # 数据范围声明：api.md 两处 + permissions.md 两行，缺一即 0。
  local api_scope perm_scope
  api_scope="$(grep -c '数据范围\*\*（#3241）' "$api" || true)"
  perm_scope="$(section "$perm" '^### 3\.2\.1 ' '^### 3\.3 ' | grep -c '数据范围（本网点 / 本商户子树）' || true)"
  scope=0
  if [ "${api_scope:-0}" -ge 2 ] && [ "${perm_scope:-0}" -ge 2 ]; then
    scope=1
  fi
  info "api_scope_sections=$api_scope perm_scope_rows=$perm_scope"

  # 旧口径残留（「仅 tenant 作用域」类表述）必须为 0。
  doc_contradiction="$(cat "$api" "$perm" | grep -cE '仅 ?tenant ?作用域|仅租户作用域' || true)"

  local put_flag=0 delete_flag=0 bdel_flag=0
  [ "${put_403:-0}" -ge 1 ] && put_flag=1
  [ "${delete_403:-0}" -ge 1 ] && delete_flag=1
  [ "${bdel_reason:-0}" -ge 1 ] && bdel_flag=1

  check DOC_PUT_403_ROW 1 "$put_flag" || MODE_FAIL=1
  check DOC_DELETE_403_ROW 1 "$delete_flag" || MODE_FAIL=1
  check DOC_BDEL_REASON_ROW 1 "$bdel_flag" || MODE_FAIL=1
  check DOC_SCOPE_STATEMENT 1 "$scope" || MODE_FAIL=1
  check DOC_CONTRADICTION 0 "$doc_contradiction" || MODE_FAIL=1

  emit DOC_PUT_403_ROW "$put_flag" || MODE_FAIL=1
  emit DOC_DELETE_403_ROW "$delete_flag" || MODE_FAIL=1
  emit DOC_BDEL_REASON_ROW "$bdel_flag" || MODE_FAIL=1
  emit DOC_SCOPE_STATEMENT "$scope" || MODE_FAIL=1
  emit DOC_CONTRADICTION "$doc_contradiction" || MODE_FAIL=1
}

row_r7() {
  ARTIFACT="$OUT_DIR/R7-regression.txt"
  BODY="$WORK/r7.body"
  : > "$BODY"
  test_db_env
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "#3241 R7：既有用例族回归 + 全仓编译 + 编译冒烟"

  local selector='TestInstrumentCRUD|TestBatchDeleteInstruments|TestInstrumentsWrite_ExplicitScope_2276|TestUpdateInstrumentExplicitZeroDeposit_2444|TestUpdateInstrumentPricingClearsOverride3198|TestBindScoped2883Callsites'

  local scope_exit crud_exit build_exit smoke_exit
  run_go_test "SCOPE" ./handlers 'TestInstrumentWriteScope3241' "$WORK/r7.scope.log" >/dev/null
  scope_exit=$?
  run_go_test "REGRESSION" ./handlers "$selector" "$WORK/r7.regression.log" >/dev/null
  crud_exit=$?
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)' "$WORK/r7.regression.log.clean" \
    | sed -E 's/ \([0-9]+\.[0-9]+s\)$//' | sed 's/^/# REGRESSION /' | tee -a "$BODY" | tail -12

  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$WORK/r7.build.log" 2>&1
  build_exit=$?
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./... -run '^$' -count=1
  ) > "$WORK/r7.smoke.log" 2>&1
  smoke_exit=$?

  info "go test ./handlers -run 'TestInstrumentWriteScope3241' exit=$scope_exit"
  info "go test ./handlers -run '<regression selector>' exit=$crud_exit"
  info "go build ./... exit=$build_exit"
  info "go test ./... -run '^\$' exit=$smoke_exit"

  check REG_SCOPE_SUITE_EXIT 0 "$scope_exit" || MODE_FAIL=1
  check REG_CRUD_SUITE_EXIT 0 "$crud_exit" || MODE_FAIL=1
  check BUILD_EXIT 0 "$build_exit" || MODE_FAIL=1
  check COMPILE_SMOKE_EXIT 0 "$smoke_exit" || MODE_FAIL=1

  emit REG_SCOPE_SUITE_EXIT "$scope_exit" || MODE_FAIL=1
  emit REG_CRUD_SUITE_EXIT "$crud_exit" || MODE_FAIL=1
  emit BUILD_EXIT "$build_exit" || MODE_FAIL=1
  emit COMPILE_SMOKE_EXIT "$smoke_exit" || MODE_FAIL=1

  [ "$scope_exit$crud_exit$build_exit$smoke_exit" = "0000" ] || MODE_FAIL=1
}

# ASCII 文案闸的归属化工具（#3241 Rev 2 / 与 pre-ready P22 同实现）。
# ascii_keys <log> <NEW_ASCII|NEW_EXPR> — 该次扫描的键集（LC_ALL=C 排序去重）。
ascii_keys() {
  sed -n "s/^$2: //p" "$1" 2>/dev/null | LC_ALL=C sort -u
}

# ascii_setdiff_count <branch-keys> <base-keys> — |branch − base|（P22 同实现）。
ascii_setdiff_count() {
  LC_ALL=C comm -13 "$2" "$1" | grep -c . || true
}

row_r8() {
  ARTIFACT="$OUT_DIR/R8-ascii-gate.txt"
  BODY="$WORK/r8.body"
  : > "$BODY"
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "#3241 R8：归属化文案闸（branch NEW_ASCII/NEW_EXPR 键集 − base 键集）"

  # 0) base ref 解析（BASE_REF → claim-base.json .base_sha → origin/develop；不得静默取 HEAD）
  local base_ref base_sha
  base_ref="${BASE_REF:-}"
  if [ -z "$base_ref" ] && [ -f "$OUT_DIR/claim-base.json" ]; then
    base_ref="$(jq -r '.base_sha // empty' "$OUT_DIR/claim-base.json" 2>/dev/null || true)"
  fi
  [ -n "$base_ref" ] || base_ref="origin/develop"
  if ! base_sha="$(git rev-parse --verify "${base_ref}^{commit}" 2>/dev/null)"; then
    echo "ERROR: R8 base ref unresolvable: $base_ref (infrastructure error; refusing to judge)" >&2
    exit 2
  fi
  info "base_ref=$base_ref"
  info "base_sha=$base_sha"

  # 1) branch 扫描（当前工作树；清掉外部覆盖，避免环境变量污染）
  local br_rc base_rc
  ( unset ASCII_SCAN_ROOT ASCII_BASELINE ASCII_EXPR_BASELINE
    bash scripts/scan-ascii-messages.sh --check ) > "$WORK/r8-branch.log" 2>&1
  br_rc=$?
  if [ "$br_rc" != "0" ] && [ "$br_rc" != "1" ]; then
    echo "ERROR: R8 branch scan unusable (rc=$br_rc)" >&2
    sed -n '1,20p' "$WORK/r8-branch.log" >&2
    exit 2
  fi

  # 2) base 扫描（抽取集与 pre-ready P22 一致；cwd = scratch 目录，用该树自己的基线）
  local base_dir="$WORK/r8-base" p
  mkdir -p "$base_dir"
  for p in scripts/scan-ascii-messages.sh docs/ops/ascii-message-baseline.txt \
           docs/ops/ascii-message-expr-baseline.txt backend/handlers backend/middleware; do
    if ! git archive "$base_sha" "$p" 2>/dev/null | tar -x -C "$base_dir" 2>/dev/null; then
      echo "ERROR: R8 base extraction failed at $base_sha:$p" >&2
      exit 2
    fi
  done
  ( cd "$base_dir" && unset ASCII_SCAN_ROOT ASCII_BASELINE ASCII_EXPR_BASELINE
    bash scripts/scan-ascii-messages.sh --check ) > "$WORK/r8-base.log" 2>&1
  base_rc=$?

  # 3) rc 契约：0/1 可用；base 不可用（抽取失败 / rc∉{0,1} / PARSE_ERROR>0 / 缺聚合行）→ exit 2
  local base_parse
  base_parse="$(sed -n 's/^PARSE_ERROR=//p' "$WORK/r8-base.log" | tail -1)"
  case "$base_parse" in ''|*[!0-9]*) base_parse="" ;; esac
  if { [ "$base_rc" != "0" ] && [ "$base_rc" != "1" ]; } \
     || ! grep -q '^NEW_ASCII=' "$WORK/r8-base.log" \
     || { [ -n "$base_parse" ] && [ "$base_parse" -gt 0 ]; }; then
    echo "ERROR: R8 base scan unusable (rc=$base_rc parse_error=${base_parse:-?}) at $base_sha" >&2
    sed -n '1,20p' "$WORK/r8-base.log" >&2
    exit 2
  fi

  # 原始统计（注释行，仅审计用，不参与 token 判定）
  grep -E '^(CURRENT_TOTAL|CURRENT_ROWS|BASELINE_ROWS|NEW|REMOVED|EXPR_TOTAL|EXPR_KEYS|EXPR_BASELINE_ROWS|NEW_EXPR|NEW_ASCII|PARSE_ERROR)=' "$WORK/r8-branch.log" \
    | sed 's/^/# ASCII /' | tee -a "$BODY"
  grep -E '^(CURRENT_TOTAL|CURRENT_ROWS|BASELINE_ROWS|NEW|REMOVED|EXPR_TOTAL|EXPR_KEYS|EXPR_BASELINE_ROWS|NEW_EXPR|NEW_ASCII|PARSE_ERROR)=' "$WORK/r8-branch.log" \
    | sed 's/^/# ASCII raw_branch rc='"$br_rc"' /' | tee -a "$BODY"
  grep -E '^(CURRENT_TOTAL|CURRENT_ROWS|BASELINE_ROWS|NEW|REMOVED|EXPR_TOTAL|EXPR_KEYS|EXPR_BASELINE_ROWS|NEW_EXPR|NEW_ASCII|PARSE_ERROR)=' "$WORK/r8-base.log" \
    | sed 's/^/# ASCII raw_base base='"$base_sha"' rc='"$base_rc"' /' | tee -a "$BODY"

  # 4) 键集差（LC_ALL=C，与 P22 的 p22_setdiff_count 同实现）
  ascii_keys "$WORK/r8-branch.log" NEW_ASCII > "$WORK/r8-branch-ascii.txt"
  ascii_keys "$WORK/r8-branch.log" NEW_EXPR > "$WORK/r8-branch-expr.txt"
  ascii_keys "$WORK/r8-base.log" NEW_ASCII > "$WORK/r8-base-ascii.txt"
  ascii_keys "$WORK/r8-base.log" NEW_EXPR > "$WORK/r8-base-expr.txt"

  local new_literal new_expr parse_error scan_exit base_trunk
  new_literal="$(ascii_setdiff_count "$WORK/r8-branch-ascii.txt" "$WORK/r8-base-ascii.txt")"
  new_expr="$(ascii_setdiff_count "$WORK/r8-branch-expr.txt" "$WORK/r8-base-expr.txt")"
  base_trunk="$(grep -c . "$WORK/r8-base-ascii.txt" 2>/dev/null || true)"
  parse_error="$(sed -n 's/^PARSE_ERROR=//p' "$WORK/r8-branch.log" | tail -1)"
  case "$parse_error" in ''|*[!0-9]*) parse_error="-1" ;; esac
  scan_exit=1
  [ "$new_literal" = "0" ] && [ "$new_expr" = "0" ] && [ "$parse_error" = "0" ] && scan_exit=0

  # 归属明细（注释行）：本单新增的键必须为空；base 自身存量键仅作报告。
  LC_ALL=C comm -13 "$WORK/r8-base-ascii.txt" "$WORK/r8-branch-ascii.txt" \
    | sed 's/^/# ASCII branch_only_new_ascii: /' | tee -a "$BODY"
  LC_ALL=C comm -13 "$WORK/r8-base-expr.txt" "$WORK/r8-branch-expr.txt" \
    | sed 's/^/# ASCII branch_only_new_expr: /' | tee -a "$BODY"
  [ -n "${base_trunk:-}" ] || base_trunk=0
  info "ASCII_TRUNK_NEW_ASCII=$base_trunk（base 自身存量漂移，只报告不判红）"

  check ASCII_NEW_LITERAL 0 "$new_literal" || MODE_FAIL=1
  check ASCII_NEW_EXPR 0 "$new_expr" || MODE_FAIL=1
  check ASCII_PARSE_ERROR 0 "$parse_error" || MODE_FAIL=1
  check ASCII_SCAN_EXIT 0 "$scan_exit" || MODE_FAIL=1

  emit ASCII_NEW_LITERAL "$new_literal" || MODE_FAIL=1
  emit ASCII_NEW_EXPR "$new_expr" || MODE_FAIL=1
  emit ASCII_PARSE_ERROR "$parse_error" || MODE_FAIL=1
  emit ASCII_SCAN_EXIT "$scan_exit" || MODE_FAIL=1

  [ "$scan_exit" = "0" ] || MODE_FAIL=1
}

# --- 逐行执行 -----------------------------------------------------------------
FINISH_FAILED=0
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
  ARTIFACT=""
  BODY=""
  "row_$row"
  if [ -z "$ARTIFACT" ]; then
    echo "ERROR: row $row produced no artifact" >&2
    exit 2
  fi

  if [ "$MODE_FAIL" = "1" ]; then
    {
      cat "$PROVENANCE"
      cat "$BODY"
      printf 'RESULT: FAIL\n'
    } > "$ARTIFACT"
    echo "ERROR: $row 的机器断言未通过（见上方 MISMATCH 行）" >&2
    printf 'ARTIFACT:%s\n' "$ARTIFACT"
    exit 1
  fi

  {
    cat "$PROVENANCE"
    cat "$BODY"
  } > "$ARTIFACT"

  FINISH_OUT="$(verify_lib_finish "$ISSUE" 2>&1)"
  FINISH_RC=$?

  RESULT_LINE="$(printf '%s\n' "$FINISH_OUT" | grep -E '^RESULT: (PASS|FAIL)$' | tail -1)"
  [ -n "$RESULT_LINE" ] || RESULT_LINE="RESULT: FAIL"
  printf '%s\n' "$RESULT_LINE" >> "$ARTIFACT"
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$ARTIFACT"

  # 兄弟行 artifact 尚未落盘时对账必然 FAIL（预期）：继续写剩余行，末尾统一判红；
  # 按行序跑完后再跑一遍即可全绿（已落盘的 artifact 不会被写成 PASS）。
  [ "$FINISH_RC" = "0" ] || FINISH_FAILED=1
done

exit "$FINISH_FAILED"
