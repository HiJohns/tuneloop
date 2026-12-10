#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3297.sh — evidence runner for #3297
#   扫码绑定合并后，人员管理员工列表展示「管理员创建员工账号时设定的姓名」
#
# 用法：bash scripts/verify-3297.sh <r1|r2|r3|r4|selfcheck>
#   r1  docs/evidence/3297/R1-name-transfer.txt
#       姓名随员工身份转移：Y.name = X.name（X 名不变）、审计 name_transfer=migrated、
#       重放幂等；**负例** IAM 未授权 → 不改名 + 审计 none + staff 行留在 X
#   r2  docs/evidence/3297/R2-personnel-list.txt
#       生产入口 GET /api/admin/personnel（merchant_admin）：列表读 users.name、
#       搜索同列、改名即时生效（证明不是读已废止的 X 行）
#   r3  docs/evidence/3297/R3-iam-mirror.txt
#       IAM 账户名镜像：本地事务后 PUT 一次；**负例** PUT 500 → 显式返回 error 且
#       本地姓名保留；重放重试镜像；失败文案不再特指「本地」（静态核对）
#   r4  docs/evidence/3297/R4-docs.txt
#       文档口径：api.md 合并语义 + 人员管理姓名来源、ui.md 姓名列、cases 合并表姓名行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 与计划 `## Evidence Contract` 自动对账）。
#   * token 的唯一源是计划合同；本脚本只采集/计算取值，不自定义 token 名。
#   * 重命令经 host 锁（heavy-run.sh，AGENTS #2651）；本层不嵌套同一 scope 的锁。
#   * 每个 mode 只把自己的产物写到 stdout；缺失的兄弟产物按同一实现补齐
#     （VERIFY_3297_NO_SIBLING=1 可关闭），使单行也能独立对账。
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=3297
OUT_DIR="docs/evidence/$ISSUE"
SCRATCH="tmp/verify-$ISSUE"
TEST_FILE="account_merge_name_3297_test.go"

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"
# shellcheck source=scripts/go-test-guard.sh
. "$ROOT/scripts/go-test-guard.sh"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|selfcheck) ;;
  *)
    sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

# 本机 /tmp 是受限 tmpfs（写入 ~40MB 即 EDQUOT）：Go 临时目录一律放 home 侧缓存。
GO_TMP="$HOME/.cache/tuneloop-build-$ISSUE"
mkdir -p "$OUT_DIR" "$SCRATCH" "$GO_TMP" || exit 2
export TMPDIR="$GO_TMP"
export GOTMPDIR="$GO_TMP"

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
# 缺库必须红：不允许用「跳过」冒充通过（计划 Input Truth 的损坏输入拒绝条款）。
unset TUNELOOP_TEST_ALLOW_SKIP

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

emit() { verify_lib_emit "$1"; }

# test_log <mode> <selector> — 跑一次定向用例，日志落 tmp；输出日志路径。
test_log() {
  local mode="$1" sel="$2" log="$SCRATCH/$1.log"
  ( cd "$ROOT/backend" && run_heavy go test ./handlers -run "$sel" -count=1 -v ) > "$log" 2>&1
  printf '%s\n' "$log"
}

# tok_from_log <log> <TOKEN> — 采集 `T3297_LOG_<TOKEN>=<int>` 的取值；缺失输出 "-"。
tok_from_log() {
  local v
  v="$(grep -oE "T3297_LOG_$2=[0-9]+" "$1" 2>/dev/null | tail -1 | cut -d= -f2)"
  printf '%s\n' "${v:--}"
}

# guard_flag <log> — go-test-guard 判据（零匹配 / 全 skip 即 0）。
guard_flag() {
  if gtg_verify_log "$1" "verify-$ISSUE" > "$SCRATCH/guard-$(basename "$1")" 2>&1; then
    printf '1\n'
  else
    printf '0\n'
  fi
}

# cases_passed <log> — 顶层 `--- PASS:` 行数（子测试带缩进，不计）。
cases_passed() {
  local n
  n="$(grep -cE '^--- PASS: ' "$1" 2>/dev/null || true)"
  printf '%s\n' "${n:-0}"
}

# count_anchor <file> <fixed-string> — 固定串命中次数（缺失文件记 0）。
count_anchor() {
  local n
  n="$(grep -cF -- "$2" "$1" 2>/dev/null || true)"
  printf '%s\n' "${n:-0}"
}

# anchor_line <file> <fixed-string> — 首次命中行号（无命中输出 0）。
anchor_line() {
  local n
  n="$(grep -nF -- "$2" "$1" 2>/dev/null | head -1 | cut -d: -f1)"
  printf '%s\n' "${n:-0}"
}

# ---------------------------------------------------------------------------
# R1：姓名随员工身份转移（授权态 + 未授权负例）
# ---------------------------------------------------------------------------
row_r1() {
  local log
  log="$(test_log r1 'TestAccountMergeTransfersAdminAssignedName_3297$|TestAccountMergeNameSkippedWithoutIAMGrant_3297$')"
  local guard cases
  guard="$(guard_flag "$log")"
  cases="$(cases_passed "$log")"
  # 守卫失败（零用例 / 全 skip）时全部 token 记 0，产物不靠退出码判绿。
  if [ "$guard" != "1" ]; then cases=0; fi

  printf '%s\n' "$PROV"
  echo "# #3297 R1 — 合并后 Y.name = 管理员设定姓名（X.name 不变）、审计 name_transfer、重放幂等"
  echo "# 用例: TestAccountMergeTransfersAdminAssignedName_3297（授权态）+ TestAccountMergeNameSkippedWithoutIAMGrant_3297（负例）"
  echo "# 夹具: seedMergeEnv2567（X=原员工C/merchant_staff、Y=顾客A/USER，均为既有本地行）"
  echo "# go-test-guard=$( [ "$guard" = "1" ] && echo PASS || echo FAIL ) 顶层 --- PASS: $cases"
  emit "R1_SURVIVOR_NAME_IS_ADMIN=$(tok_from_log "$log" R1_SURVIVOR_NAME_IS_ADMIN)"
  emit "R1_RETIRED_NAME_UNCHANGED=$(tok_from_log "$log" R1_RETIRED_NAME_UNCHANGED)"
  emit "R1_RETIRED_OBSOLETE=$(tok_from_log "$log" R1_RETIRED_OBSOLETE)"
  emit "R1_SURVIVOR_ACTIVE=$(tok_from_log "$log" R1_SURVIVOR_ACTIVE)"
  emit "R1_AUDIT_NAME_TRANSFER_MIGRATED=$(tok_from_log "$log" R1_AUDIT_NAME_TRANSFER_MIGRATED)"
  emit "R1_AUDIT_COUNT=$(tok_from_log "$log" R1_AUDIT_COUNT)"
  emit "R1_REPLAY_NAME_STABLE=$(tok_from_log "$log" R1_REPLAY_NAME_STABLE)"
  emit "R1_SKIP_NO_GRANT_NAME_UNCHANGED=$(tok_from_log "$log" R1_SKIP_NO_GRANT_NAME_UNCHANGED)"
  emit "R1_SKIP_NO_GRANT_AUDIT_NONE=$(tok_from_log "$log" R1_SKIP_NO_GRANT_AUDIT_NONE)"
  emit "R1_CASES_PASSED=$cases"
}

# ---------------------------------------------------------------------------
# R2：人员管理列表（生产入口）显示管理员设定姓名
# ---------------------------------------------------------------------------
row_r2() {
  local log
  log="$(test_log r2 'TestPersonnelShowsAdminAssignedName_3297$')"
  local guard cases
  guard="$(guard_flag "$log")"
  cases="$(cases_passed "$log")"
  if [ "$guard" != "1" ]; then cases=0; fi

  printf '%s\n' "$PROV"
  echo "# #3297 R2 — 生产入口 GET /api/admin/personnel（merchant_admin 上下文）"
  echo "# 用例: TestPersonnelShowsAdminAssignedName_3297（列表/搜索/改名三态）"
  echo "# go-test-guard=$( [ "$guard" = "1" ] && echo PASS || echo FAIL ) 顶层 --- PASS: $cases"
  emit "R2_LIST_ROW_COUNT=$(tok_from_log "$log" R2_LIST_ROW_COUNT)"
  emit "R2_LIST_NAME_IS_ADMIN=$(tok_from_log "$log" R2_LIST_NAME_IS_ADMIN)"
  emit "R2_LIST_ROW_IS_SURVIVOR=$(tok_from_log "$log" R2_LIST_ROW_IS_SURVIVOR)"
  emit "R2_SEARCH_ADMIN_NAME_HITS=$(tok_from_log "$log" R2_SEARCH_ADMIN_NAME_HITS)"
  emit "R2_SEARCH_PERSONAL_NAME_HITS=$(tok_from_log "$log" R2_SEARCH_PERSONAL_NAME_HITS)"
  emit "R2_RENAME_REFLECTED=$(tok_from_log "$log" R2_RENAME_REFLECTED)"
  emit "R2_CASES_PASSED=$cases"
}

# ---------------------------------------------------------------------------
# R3：IAM 账户名镜像（含失败负例、重放重试）+ 失败文案中性化
# ---------------------------------------------------------------------------
row_r3() {
  local log
  log="$(test_log r3 'TestMergedNameMirrorsToIAM_3297$')"
  local guard cases
  guard="$(guard_flag "$log")"
  cases="$(cases_passed "$log")"
  if [ "$guard" != "1" ]; then cases=0; fi

  # 静态：两处中性文案（wechat_bind.go / user_staff.go），且旧文案（特指「本地」）必须为 0。
  local neutral_hits old_hits neutral
  neutral_hits="$(grep -oF '员工身份同步未完成' backend/handlers/wechat_bind.go backend/handlers/user_staff.go 2>/dev/null | wc -l | tr -d ' ')"
  old_hits="$(grep -oF '员工身份本地数据同步失败' backend/handlers/wechat_bind.go backend/handlers/user_staff.go 2>/dev/null | wc -l | tr -d ' ')"
  if [ "${old_hits:-0}" = "0" ]; then neutral="${neutral_hits:-0}"; else neutral=0; fi

  printf '%s\n' "$PROV"
  echo "# #3297 R3 — 本地事务后镜像 IAM 账户名（PUT /api/v1/users/:id）；失败显式返回 + 重放重试"
  echo "# 用例: TestMergedNameMirrorsToIAM_3297（假 IAM 200 → 500 → 200 三态 + 重放）"
  echo "# 静态: 中性文案「员工身份同步未完成」命中 ${neutral_hits:-0} 处；旧文案「员工身份本地数据同步失败」命中 ${old_hits:-0} 处（必须 0）"
  echo "# go-test-guard=$( [ "$guard" = "1" ] && echo PASS || echo FAIL ) 顶层 --- PASS: $cases"
  emit "R3_IAM_PUT_COUNT=$(tok_from_log "$log" R3_IAM_PUT_COUNT)"
  emit "R3_IAM_PUT_NAME_IS_ADMIN=$(tok_from_log "$log" R3_IAM_PUT_NAME_IS_ADMIN)"
  emit "R3_MIRROR_ERROR_RETURNED=$(tok_from_log "$log" R3_MIRROR_ERROR_RETURNED)"
  emit "R3_LOCAL_NAME_KEPT_ON_MIRROR_FAIL=$(tok_from_log "$log" R3_LOCAL_NAME_KEPT_ON_MIRROR_FAIL)"
  emit "R3_REPLAY_MIRROR_RETRIED=$(tok_from_log "$log" R3_REPLAY_MIRROR_RETRIED)"
  emit "R3_WARNING_TEXT_NEUTRAL=$neutral"
  emit "R3_CASES_PASSED=$cases"
}

# ---------------------------------------------------------------------------
# R4：文档口径（静态锚点 + 段序）
# ---------------------------------------------------------------------------
row_r4() {
  local api ui cases_doc
  api="docs/spec/api/api.md"
  ui="docs/spec/ui/ui.md"
  cases_doc="docs/cases/account-select.md"
  for f in "$api" "$ui" "$cases_doc"; do
    [ -f "$f" ] || { echo "ERROR: missing $f" >&2; return 2; }
  done

  local merge_hits merge_line mirror_line merge_ok
  merge_hits="$(count_anchor "$api" '#3297 姓名承继')"
  merge_line="$(anchor_line "$api" '#3297 姓名承继')"
  mirror_line="$(anchor_line "$api" '#2794 多值镜像')"
  # 段序：#3297 姓名承继必须在合并行为「#2794 多值镜像」之后（同一节内）。
  if [ "$merge_hits" = "1" ] && [ "$merge_line" -gt "$mirror_line" ] 2>/dev/null; then merge_ok=1; else merge_ok=0; fi

  local personnel_hits personnel_line section_line personnel_ok
  personnel_hits="$(count_anchor "$api" '姓名来源（#3297）')"
  personnel_line="$(anchor_line "$api" '姓名来源（#3297）')"
  section_line="$(anchor_line "$api" '### 10.18 人员管理')"
  if [ "$personnel_hits" = "1" ] && [ "$personnel_line" -gt "$section_line" ] 2>/dev/null; then personnel_ok=1; else personnel_ok=0; fi

  local ui_hits cases_hits
  ui_hits="$(count_anchor "$ui" '姓名列（#3297）')"
  cases_hits="$(count_anchor "$cases_doc" '姓名（#3297）')"

  printf '%s\n' "$PROV"
  echo "# #3297 R4 — 文档口径同步（静态锚点；无网络/无 DB）"
  echo "# api.md 合并语义行=$merge_line（> #2794 多值镜像行=$mirror_line）；人员管理段行=$personnel_line（> ### 10.18 人员管理 行=$section_line）"
  emit "R4_API_MERGE_NAME=$merge_ok"
  emit "R4_API_PERSONNEL_NAME=$personnel_ok"
  emit "R4_UI_PERSONNEL_NAME=$( [ "$ui_hits" = "1" ] && echo 1 || echo 0 )"
  emit "R4_CASE_ACCOUNT_SELECT_NAME=$( [ "$cases_hits" = "1" ] && echo 1 || echo 0 )"
}

row_out() { # <mode> — 生成该行内容（stdout）
  case "$1" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    *) return 2 ;;
  esac
}

art_of() {
  case "$1" in
    r1) echo "$OUT_DIR/R1-name-transfer.txt" ;;
    r2) echo "$OUT_DIR/R2-personnel-list.txt" ;;
    r3) echo "$OUT_DIR/R3-iam-mirror.txt" ;;
    r4) echo "$OUT_DIR/R4-docs.txt" ;;
  esac
}

# 兄弟产物补齐：让任意单行都能独立对账（否则 verify_lib_finish 会对缺失行判红）。
ensure_siblings() {
  [ "${VERIFY_3297_NO_SIBLING:-0}" = "1" ] && return 0
  local m art
  for m in r1 r2 r3 r4; do
    [ "$m" = "$MODE" ] && continue
    art="$(art_of "$m")"
    [ -s "$art" ] && continue
    ( VERIFY_3297_NO_SIBLING=1 row_out "$m" > "$art" 2>&1 ) || true
  done
  return 0
}

if [ "$MODE" = "selfcheck" ]; then
  printf '%s\n' "$PROV"
  echo "SELFCHECK: wiring ok (r1/r2/r3/r4)"
  verify_lib_finish "$ISSUE"
  exit $?
fi

ensure_siblings
row_out "$MODE"
verify_lib_finish "$ISSUE"
exit $?
