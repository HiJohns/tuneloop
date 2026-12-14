#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-3234.sh — evidence runner for #3234
#   数据可见范围口径：直属员工商户子树、多网点员工当前登录网点
#   （撤销 #1911 的「按 site_members 全部站点聚合」；筛选选项 sites 同 scope 收敛）
#
# 用法：bash scripts/verify-3234.sh <r1|r2|r3|r4|r5|r6|r7|selfcheck>
#   r1  docs/evidence/3234/R1-visible-org.txt       可见组织唯一谓词（#3234 + #2849 + #3257）
#   r2  docs/evidence/3234/R2-instrument-scope.txt  乐器列表口径（GET /api/instruments）
#   r3  docs/evidence/3234/R3-loss-ledger-flip.txt  丢失台账随乐器口径（#2515 R3 翻转 +#2615 列表不回归）
#   r4  docs/evidence/3234/R4-inventory-sites.txt   库存（rent-setting）+ 网点列表
#   r5  docs/evidence/3234/R5-filter-sites.txt      筛选选项 sites 下拉收敛
#   r6  docs/evidence/3234/R6-build-smoke.txt       构建 + 全包编译冒烟
#   r7  docs/evidence/3234/R7-export-fixture.txt    #2578 共享导出夹具 org 域修正（#2578/#2586/#2702）
#
# 约定（#3046）：
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账；
#     token 期望值的唯一来源是 `docs/evidence/3234/plan.md` 的 `## Evidence Contract`
#     （本脚本只做解析/emit，不手写期望值）。
#   * 任一行失败 → `RESULT: FAIL` + exit 1。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁只包命令本身）。
#   * 只跑 `-run` 定向用例，禁止回显/执行全量套件（P20 / #2651）。
#   * 对账是全套（r1..r7 产物齐备）后才全绿：首遍生成全部产物，第二遍全绿。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|selfcheck) ;;
  *)
    sed -n '3,25p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3234
OUT_DIR="$REPO/docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" "$REPO/tmp"

if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

# 测试库：一次性实例（127.0.0.1:15433 / tuneloop_test_3234），不碰开发库。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3234}"
# 注意：**不导出** IAM_NAMESPACE / IAM_SECRET —— handlers 的 TestMain 负责提供，
# 导出会改写可见范围用例的假 IAM 路径（stub 按前缀应答，仍会失真）。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3234}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE" "$REPO/tmp"

HEAD_SHA="$(git rev-parse HEAD)"
# #3434: fix commit is an immutable pin；禁止由历史反推。
FIX_COMMIT_PIN="108c3c177e68f0896ea3d936913935db2185fa2e"
FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null || {
  echo "FATAL: FIX_REF=$FIX_SHA 不是 HEAD($HEAD_SHA) 的祖先" >&2
  exit 3
}
prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"
RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; RC=1; }

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

# go_case <pkg> <run-regex> <raw-log> —— 定向用例（-v 以取 token），返回测试退出码
go_case() {
  local pkg=$1 pattern=$2 raw=$3
  ( cd "$REPO/backend" && heavy go test "$pkg" -count=1 -v -run "$pattern" ) > "$raw" 2>&1
}

# tokens_from <raw-log> —— 抽出行首 `TOKEN=<int>` 行（测试用 fmt.Printf 输出）
tokens_from() {
  grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$1" >> "$LOG" 2>/dev/null || true
}

# field_of <raw-log> <KEY> —— 取某行内 `KEY=<value>` 的值（用于 #2515 既有 token 行）
field_of() {
  grep -E "$2=" "$1" 2>/dev/null | tail -1 | grep -oE "$2=[^ ]+" | head -1 | cut -d= -f2
}

emit() { verify_lib_emit "$1" >> "$LOG" || fail "EMIT_INVALID $1"; }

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
  cat "$body" > "$art"
  # 冻结 stdout/stderr：之后任何写入都会落回调用方重定向的同一文件起点并覆盖首行。
  exec 1>/dev/null 2>/dev/null
  if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
    return 1
  fi
  return 0
}

case "$MODE" in

r1)
  raw="$WORK/r1.log"
  # 同一次 `-run TestVisibleOrgIDs` 命中三个用例（同包）：
  #   TestVisibleOrgIDs3234（本单 D1 矩阵）/ TestVisibleOrgIDs2849 / TestVisibleOrgIDsTechnicianFn3257。
  go_case ./middleware 'TestVisibleOrgIDs' "$raw"
  test_rc=$?
  tokens_from "$raw"
  note "R1_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "可见组织谓词用例未通过（见 R1_TEST_EXIT）"; tail -60 "$raw" >> "$LOG"; }
  gtg_verify_log "$raw" "r1 TestVisibleOrgIDs" >> "$LOG" 2>&1 || fail "零用例/全 skip 守卫判红（r1）"
  emit "R1_TEST_EXIT=$test_rc"
  finish "R1-visible-org.txt" || exit 1
  ;;

r2)
  raw="$WORK/r2.log"
  # 含本单新增的 TestScope3234Instruments_* 与 #1911 翻转后的
  # TestScope3234Instruments_MultiSiteStaffCurrentSite（同前缀，同一 fixture 口径）。
  go_case ./handlers 'TestScope3234Instruments' "$raw"
  test_rc=$?
  tokens_from "$raw"
  note "R2_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "乐器列表口径用例未通过（见 R2_TEST_EXIT）"; tail -60 "$raw" >> "$LOG"; }
  gtg_verify_log "$raw" "r2 TestScope3234Instruments" >> "$LOG" 2>&1 || fail "零用例/全 skip 守卫判红（r2）"
  emit "R2_TEST_EXIT=$test_rc"
  finish "R2-instrument-scope.txt" || exit 1
  ;;

r3)
  raw="$WORK/r3.log"
  # 同域 `-run TestInstrumentLoss`：#2515（台账随乐器口径翻转）、#2615（列表/legacy
  # 分页不回归，夹具 org 域见计划 §2 D10 / §3 F6）、#2510 与基础用例一并复跑。
  #   #2515 行内 token：`R1 ... SITE_A_IDS=[...] CROSS_SITE_LEAK=0` /
  #                     `R3 ... MULTISITE_SEES=1 ... MULTISITE_SITE_B=0`
  #   #2615 `t.Logf` 行内 token：LOSS_LIST_* / LOSS_LEGACY_NO_PARAMS_*
  go_case ./handlers 'TestInstrumentLoss' "$raw"
  test_rc=$?
  note "R3_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "丢失台账用例未通过（见 R3_TEST_EXIT）"; tail -60 "$raw" >> "$LOG"; }
  gtg_verify_log "$raw" "r3 TestInstrumentLoss" >> "$LOG" 2>&1 || fail "零用例/全 skip 守卫判红（r3）"

  site_a_ids="$(field_of "$raw" 'SITE_A_IDS')"
  site_a_rows="$(printf '%s' "$site_a_ids" | tr -d '[]' | tr ',' '\n' | grep -cE '^[0-9a-fA-F-]{36}$' || true)"
  cross_leak="$(field_of "$raw" 'CROSS_SITE_LEAK')"
  multisite_sees="$(field_of "$raw" 'MULTISITE_SEES')"
  multisite_site_b="$(field_of "$raw" 'MULTISITE_SITE_B')"

  # #2615 列表/legacy 分页 token（只解析测试输出，不手写期望值）
  loss_list_total="$(field_of "$raw" 'LOSS_LIST_TOTAL')"
  loss_list_page_len="$(field_of "$raw" 'LOSS_LIST_PAGE_LEN')"
  loss_list_status_open="$(field_of "$raw" 'LOSS_LIST_STATUS_OPEN')"
  loss_list_status_restored="$(field_of "$raw" 'LOSS_LIST_STATUS_RESTORED')"
  legacy_no_params_rows="$(field_of "$raw" 'LOSS_LEGACY_NO_PARAMS_ROWS')"
  legacy_no_params_total="$(field_of "$raw" 'LOSS_LEGACY_NO_PARAMS_TOTAL')"

  note "R3_PARSED site_a_ids=$site_a_ids site_a_rows=$site_a_rows cross_leak=$cross_leak multisite_sees=$multisite_sees multisite_site_b=$multisite_site_b list_total=$loss_list_total list_page_len=$loss_list_page_len list_open=$loss_list_status_open list_restored=$loss_list_status_restored legacy_rows=$legacy_no_params_rows legacy_total=$legacy_no_params_total"
  for pair in "site_a_rows:SITE_A_IDS" "cross_leak:CROSS_SITE_LEAK" "multisite_sees:MULTISITE_SEES" "multisite_site_b:MULTISITE_SITE_B" \
              "loss_list_total:LOSS_LIST_TOTAL" "loss_list_page_len:LOSS_LIST_PAGE_LEN" \
              "loss_list_status_open:LOSS_LIST_STATUS_OPEN" "loss_list_status_restored:LOSS_LIST_STATUS_RESTORED" \
              "legacy_no_params_rows:LOSS_LEGACY_NO_PARAMS_ROWS" "legacy_no_params_total:LOSS_LEGACY_NO_PARAMS_TOTAL"; do
    var="${pair%%:*}"; src="${pair##*:}"
    val="${!var}"
    case "$val" in
      ''|*[!0-9]*) fail "无法解析 ${src}（原始 token 行缺失）" ;;
    esac
  done

  emit "LOSS_SITE_A_ROWS=${site_a_rows:-0}"
  emit "LOSS_MULTISITE_ROWS=${multisite_sees:-0}"
  emit "LOSS_MULTISITE_SITE_B_ROWS=${multisite_site_b:-0}"
  emit "LOSS_CROSS_SITE_LEAK=${cross_leak:-0}"
  emit "LOSS_LIST_TOTAL=${loss_list_total:-0}"
  emit "LOSS_LIST_PAGE_LEN=${loss_list_page_len:-0}"
  emit "LOSS_LIST_STATUS_OPEN=${loss_list_status_open:-0}"
  emit "LOSS_LIST_STATUS_RESTORED=${loss_list_status_restored:-0}"
  emit "LOSS_LEGACY_NO_PARAMS_ROWS=${legacy_no_params_rows:-0}"
  emit "LOSS_LEGACY_NO_PARAMS_TOTAL=${legacy_no_params_total:-0}"
  emit "R3_TEST_EXIT=$test_rc"
  finish "R3-loss-ledger-flip.txt" || exit 1
  ;;

r4)
  raw="$WORK/r4.log"
  go_case ./handlers 'TestScope3234Inventory' "$raw"
  test_rc=$?
  tokens_from "$raw"
  note "R4_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "库存/网点列表用例未通过（见 R4_TEST_EXIT）"; tail -60 "$raw" >> "$LOG"; }
  gtg_verify_log "$raw" "r4 TestScope3234Inventory" >> "$LOG" 2>&1 || fail "零用例/全 skip 守卫判红（r4）"
  emit "R4_TEST_EXIT=$test_rc"
  finish "R4-inventory-sites.txt" || exit 1
  ;;

r5)
  raw="$WORK/r5.log"
  go_case ./handlers 'TestScope3234FilterSites' "$raw"
  test_rc=$?
  tokens_from "$raw"
  note "R5_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "筛选选项 sites 用例未通过（见 R5_TEST_EXIT）"; tail -60 "$raw" >> "$LOG"; }
  gtg_verify_log "$raw" "r5 TestScope3234FilterSites" >> "$LOG" 2>&1 || fail "零用例/全 skip 守卫判红（r5）"
  emit "R5_TEST_EXIT=$test_rc"
  finish "R5-filter-sites.txt" || exit 1
  ;;

r6)
  build_log="$WORK/r6-build.log"
  smoke_log="$WORK/r6-smoke.log"
  ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1
  build_rc=$?
  ( cd "$REPO/backend" && heavy go test ./... -count=1 -run '^$' ) > "$smoke_log" 2>&1
  smoke_rc=$?
  note "R6_BUILD_CMD cd backend && go build ./..."
  tail -20 "$build_log" >> "$LOG"
  note "R6_COMPILE_SMOKE_CMD cd backend && go test ./... -run '^$'"
  tail -20 "$smoke_log" >> "$LOG"
  # 编译冒烟（-run '^$'）不执行用例，按 go-test-guard.sh 的编译冒烟豁免处理；
  # 不对其套用零用例守卫（否则会向产物写入自相矛盾的 RESULT: FAIL 行）。
  note "# ZERO_CASE_GUARD: exempt (compile-smoke: -run '^$' only compiles packages)"
  [ "$build_rc" = "0" ] || fail "go build ./... 非 0（R6_BUILD_EXIT=$build_rc）"
  [ "$smoke_rc" = "0" ] || fail "编译冒烟非 0（R6_COMPILE_SMOKE_EXIT=$smoke_rc）"
  emit "R6_BUILD_EXIT=$build_rc"
  emit "R6_COMPILE_SMOKE_EXIT=$smoke_rc"
  finish "R6-build-smoke.txt" || exit 1
  ;;

r7)
  raw="$WORK/r7.log"
  # Rev 4（D11 / F7）：#2578 共享导出夹具（seedExportFixture2578）补齐 org 域后，
  # 导出/列表（#2578）、导出权限（#2586）与导出工作表（#2702）三处既有用例一起复跑。
  #   #2578 行内 token：EXPORT_SN_FILTER / EXPORT_CATEGORY_DESC / EXPORT_EXCLUDE /
  #                     EXPORT_SCOPE_SITE / EXPORT_HEADER_SN / EXPORT_ROWS_EQ_LIST
  #   #2586 行内 token：EXPORT_WITH_READ_PERM_SNS
  #   #2702 行内 token：EXPORT_HTTP / EXPORT_DATA_ROWS
  go_case ./handlers 'TestExportScope2578|TestExportPerm2586|TestExportSingleSheet2702' "$raw"
  test_rc=$?
  note "R7_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "导出/列表/权限/工作表用例未通过（见 R7_TEST_EXIT）"; tail -60 "$raw" >> "$LOG"; }
  gtg_verify_log "$raw" "r7 TestExportScope2578" >> "$LOG" 2>&1 || fail "零用例/全 skip 守卫判红（r7）"

  export_scope_site="$(field_of "$raw" 'EXPORT_SCOPE_SITE')"
  export_sn_filter="$(field_of "$raw" 'EXPORT_SN_FILTER')"
  export_category_desc="$(field_of "$raw" 'EXPORT_CATEGORY_DESC')"
  export_exclude="$(field_of "$raw" 'EXPORT_EXCLUDE')"
  export_header_sn="$(field_of "$raw" 'EXPORT_HEADER_SN')"
  export_rows_eq_list="$(field_of "$raw" 'EXPORT_ROWS_EQ_LIST')"
  export_with_read_perm_sns="$(field_of "$raw" 'EXPORT_WITH_READ_PERM_SNS')"
  export_http="$(field_of "$raw" 'EXPORT_HTTP')"
  export_data_rows="$(field_of "$raw" 'EXPORT_DATA_ROWS')"

  note "R7_PARSED scope_site=$export_scope_site sn_filter=$export_sn_filter category_desc=$export_category_desc exclude=$export_exclude header_sn=$export_header_sn rows_eq_list=$export_rows_eq_list with_read_perm_sns=$export_with_read_perm_sns http=$export_http data_rows=$export_data_rows"
  for pair in "export_scope_site:EXPORT_SCOPE_SITE" "export_sn_filter:EXPORT_SN_FILTER" \
              "export_category_desc:EXPORT_CATEGORY_DESC" "export_exclude:EXPORT_EXCLUDE" \
              "export_header_sn:EXPORT_HEADER_SN" "export_rows_eq_list:EXPORT_ROWS_EQ_LIST" \
              "export_with_read_perm_sns:EXPORT_WITH_READ_PERM_SNS" "export_http:EXPORT_HTTP" \
              "export_data_rows:EXPORT_DATA_ROWS"; do
    var="${pair%%:*}"; src="${pair##*:}"
    val="${!var}"
    case "$val" in
      ''|*[!0-9]*) fail "无法解析 ${src}（原始 token 行缺失）" ;;
    esac
  done

  emit "EXPORT_SCOPE_SITE=${export_scope_site:-0}"
  emit "EXPORT_SN_FILTER=${export_sn_filter:-0}"
  emit "EXPORT_CATEGORY_DESC=${export_category_desc:-0}"
  emit "EXPORT_EXCLUDE=${export_exclude:-0}"
  emit "EXPORT_HEADER_SN=${export_header_sn:-0}"
  emit "EXPORT_ROWS_EQ_LIST=${export_rows_eq_list:-0}"
  emit "EXPORT_WITH_READ_PERM_SNS=${export_with_read_perm_sns:-0}"
  emit "EXPORT_HTTP=${export_http:-0}"
  emit "EXPORT_DATA_ROWS=${export_data_rows:-0}"
  emit "R7_TEST_EXIT=$test_rc"
  finish "R7-export-fixture.txt" || exit 1
  ;;

esac

exit 0
