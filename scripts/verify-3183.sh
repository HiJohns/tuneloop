#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3183.sh — evidence runner for #3183
#   定价写路径加固：旧客户端 overrides 兼容层 / overrides 按键合并 / 失败可见性
#
# 用法：bash scripts/verify-3183.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]
#   r1  docs/evidence/3183/R1-legacy-overrides.txt
#       旧客户端载荷 `{id, base_daily_rate, overrides:{overdue_daily_fee}}`：
#       逾期值落库（`pricing.overdue_daily_fee`=33 元 → pricing-v2 3300 分）、
#       同名 override 键被清除、`WARN:LEGACY_OVERRIDES` 含 id 与键名。
#       → LEGACY_UPDATED / LEGACY_FAILED / LEGACY_BASE_CENTS / LEGACY_OVERDUE_CENTS
#         / LEGACY_WARN_ID / LEGACY_WARN_KEY / LEGACY_OVERRIDE_KEY_LEFT
#   r2  docs/evidence/3183/R2-explicit-regression.txt
#       纯显式载荷行为不变且**不**触发兼容层（无 WARN 行）。
#       → EXPLICIT_UPDATED / EXPLICIT_OVERDUE_CENTS / EXPLICIT_WARN_LINES / EXPLICIT_OVERRIDE_LEFT
#   r3  docs/evidence/3183/R3-rent-batch-failed.txt
#       `rent-setting/batch` 部分失败逐条可见（合法条目落库、非法/不存在条目零写入）。
#       → RENT_UPDATED / RENT_FAILED_COUNT / RENT_REASON_INVALID_OVERDUE
#         / RENT_REASON_NOT_FOUND / RENT_VALID_ROW_WRITTEN / RENT_INVALID_ROW_UNTOUCHED
#   r4  docs/evidence/3183/R4-overrides-merge.txt
#       `pricing_overrides` 按键合并：未提及键（deposit_reduced / 历史未知键）保留。
#       → KEEP_DEPOSIT_REDUCED / KEEP_DAILY_RENT / KEEP_UNKNOWN_KEY / SET_OVERDUE / LOST_KEYS
#   r5  docs/evidence/3183/R5-pc-feedback.txt
#       PC 租金设定页保存反馈（共享 `batchPricingFeedback` / `failedIds`）+ 页面接线。
#       → FB_WARN_LEVEL / FB_WARN_TEXT_FAILED / FB_SUCCESS_LEVEL / FB_FAILED_IDS
#         / RENT_PAGE_FEEDBACK_CALLS / RENT_PAGE_RAW_SUCCESS / NODE_TEST_EXIT
#   r6  docs/evidence/3183/R6-no-silent-success.txt
#       五种载荷矩阵的负例总括：响应成功 ⇒ 目标字段必须落库。
#       → MATRIX_CASES / SILENT_SUCCESS / NEG_FAILED_REPORTED / NEG_COLUMN_UNCHANGED
#   r7  docs/evidence/3183/R7-docs.txt
#       文档契约：兼容层映射表 / WARN 令牌 / 下线条件 / `rent-setting` 新小节 / UI 反馈。
#       → DOC_COMPAT_MAPPING_ROWS / DOC_WARN_TOKEN / DOC_DOWNLINE / DOC_RENT_SECTION
#         / DOC_RENT_FAILED / DOC_UI_FEEDBACK / DOC_STALE_DEPRECATED_CLAIM
#   r8  docs/evidence/3183/R8-regression.txt
#       受影响用例族（batch-pricing / rent-setting / #2444 / bind 错误）+ `go build ./...`
#       + 编译冒烟 + PC node 用例 + ESLint。
#       → REG_SUITE_EXIT / BUILD_EXIT / COMPILE_SMOKE_EXIT / NODE_TEST_EXIT / ESLINT_EXIT
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。**兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：
#     生成证据时按 r1→r8 顺序跑完，再跑一遍即可全绿；gate 内各条 affected-cmd 在
#     artifact 已提交的状态下逐条执行，各自 exit 0。
#   * 重命令（go build / go test / node --test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：只跑 `-run` 定向用例 + `-run '^$'` 编译冒烟。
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
      echo "usage: bash scripts/verify-3183.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3183.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3183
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

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="1d0937990887cd005b8b3446f90800e098402c87"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3136/#3156 同口径的 15433 实例），绝不连开发库。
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
  # 本机 /tmp 是 tmpfs（usrquota 经常打满），Go 链接会 EDQUOT；构建临时目录落到 $HOME。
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
# 改动（与 #3139/#3156 同口径），否则 P4 在 gate 内重跑上一个模式会把下一个模式判成 dirty。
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

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3183 … NAME=<int>`。
# 一行可能携带多个 token（`#3183 A=1 B=2 …`），因此按 NAME 逐个抽取。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -E '^#3183 ' "$file" 2>/dev/null     | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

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

MODE_FAIL=0
ARTIFACT=""

run_go_test() { # <label> <run-regex> <logfile>
  local label="$1" selector="$2" log="$3"
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -8
  return $rc
}

case_common_headers() { # <title>
  info "FIX_REF=$(git rev-parse "$FIX_REF")"
  info "$1"
}

row_r1() {
  ARTIFACT="$OUT_DIR/R1-legacy-overrides.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3183 R1：旧客户端 overrides 展开为显式字段并落库 + WARN:LEGACY_OVERRIDES"

  local rc
  run_go_test "LEGACY" '^TestBatchPricingLegacyOverridesCompat3183$' "$WORK/r1.log"
  rc=$?
  info "go test ./handlers -run '^TestBatchPricingLegacyOverridesCompat3183\$' exit=$rc"

  local updated failed base overdue warn_id warn_key override_left
  updated="$(pick LEGACY_UPDATED "$WORK/r1.log.clean")"
  failed="$(pick LEGACY_FAILED "$WORK/r1.log.clean")"
  base="$(pick LEGACY_BASE_CENTS "$WORK/r1.log.clean")"
  overdue="$(pick LEGACY_OVERDUE_CENTS "$WORK/r1.log.clean")"
  warn_id="$(pick LEGACY_WARN_ID "$WORK/r1.log.clean")"
  warn_key="$(pick LEGACY_WARN_KEY "$WORK/r1.log.clean")"
  override_left="$(pick LEGACY_OVERRIDE_KEY_LEFT "$WORK/r1.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check LEGACY_UPDATED 1 "$updated" || ok=0
  check LEGACY_FAILED 0 "$failed" || ok=0
  check LEGACY_BASE_CENTS 12000 "$base" || ok=0
  check LEGACY_OVERDUE_CENTS 3300 "$overdue" || ok=0
  check LEGACY_WARN_ID 1 "$warn_id" || ok=0
  check LEGACY_WARN_KEY 1 "$warn_key" || ok=0
  check LEGACY_OVERRIDE_KEY_LEFT 0 "$override_left" || ok=0

  emit LEGACY_UPDATED "$updated" || ok=0
  emit LEGACY_FAILED "$failed" || ok=0
  emit LEGACY_BASE_CENTS "$base" || ok=0
  emit LEGACY_OVERDUE_CENTS "$overdue" || ok=0
  emit LEGACY_WARN_ID "$warn_id" || ok=0
  emit LEGACY_WARN_KEY "$warn_key" || ok=0
  emit LEGACY_OVERRIDE_KEY_LEFT "$override_left" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-explicit-regression.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3183 R2：显式字段回归，兼容层不误命中（WARN 行数 0）"

  local rc
  run_go_test "EXPLICIT" '^TestBatchPricingExplicitNoLegacyWarn3183$' "$WORK/r2.log"
  rc=$?
  info "go test ./handlers -run '^TestBatchPricingExplicitNoLegacyWarn3183\$' exit=$rc"

  local updated overdue warn_lines override_left
  updated="$(pick EXPLICIT_UPDATED "$WORK/r2.log.clean")"
  overdue="$(pick EXPLICIT_OVERDUE_CENTS "$WORK/r2.log.clean")"
  warn_lines="$(pick EXPLICIT_WARN_LINES "$WORK/r2.log.clean")"
  override_left="$(pick EXPLICIT_OVERRIDE_LEFT "$WORK/r2.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check EXPLICIT_UPDATED 1 "$updated" || ok=0
  check EXPLICIT_OVERDUE_CENTS 4500 "$overdue" || ok=0
  check EXPLICIT_WARN_LINES 0 "$warn_lines" || ok=0
  check EXPLICIT_OVERRIDE_LEFT 0 "$override_left" || ok=0

  emit EXPLICIT_UPDATED "$updated" || ok=0
  emit EXPLICIT_OVERDUE_CENTS "$overdue" || ok=0
  emit EXPLICIT_WARN_LINES "$warn_lines" || ok=0
  emit EXPLICIT_OVERRIDE_LEFT "$override_left" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-rent-batch-failed.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3183 R3：rent-setting/batch 逐条失败可见（合法落库 / 非法零写入）"

  local rc
  run_go_test "RENT" '^TestRentSettingBatchFailedVisible3183$' "$WORK/r3.log"
  rc=$?
  info "go test ./handlers -run '^TestRentSettingBatchFailedVisible3183\$' exit=$rc"

  local updated count invalid_overdue not_found valid_written untouched
  updated="$(pick RENT_UPDATED "$WORK/r3.log.clean")"
  count="$(pick RENT_FAILED_COUNT "$WORK/r3.log.clean")"
  invalid_overdue="$(pick RENT_REASON_INVALID_OVERDUE "$WORK/r3.log.clean")"
  not_found="$(pick RENT_REASON_NOT_FOUND "$WORK/r3.log.clean")"
  valid_written="$(pick RENT_VALID_ROW_WRITTEN "$WORK/r3.log.clean")"
  untouched="$(pick RENT_INVALID_ROW_UNTOUCHED "$WORK/r3.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check RENT_UPDATED 1 "$updated" || ok=0
  check RENT_FAILED_COUNT 2 "$count" || ok=0
  check RENT_REASON_INVALID_OVERDUE 1 "$invalid_overdue" || ok=0
  check RENT_REASON_NOT_FOUND 1 "$not_found" || ok=0
  check RENT_VALID_ROW_WRITTEN 1 "$valid_written" || ok=0
  check RENT_INVALID_ROW_UNTOUCHED 1 "$untouched" || ok=0

  emit RENT_UPDATED "$updated" || ok=0
  emit RENT_FAILED_COUNT "$count" || ok=0
  emit RENT_REASON_INVALID_OVERDUE "$invalid_overdue" || ok=0
  emit RENT_REASON_NOT_FOUND "$not_found" || ok=0
  emit RENT_VALID_ROW_WRITTEN "$valid_written" || ok=0
  emit RENT_INVALID_ROW_UNTOUCHED "$untouched" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r4() {
  ARTIFACT="$OUT_DIR/R4-overrides-merge.txt"
  BODY="$WORK/r4.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3183 R4：pricing_overrides 按键合并，未提及键全部保留"

  local rc
  run_go_test "KEEP" '^TestRentSettingBatchPreservesOverrides3183$' "$WORK/r4.log"
  rc=$?
  info "go test ./handlers -run '^TestRentSettingBatchPreservesOverrides3183\$' exit=$rc"

  local deposit_reduced daily_rent unknown_key set_overdue lost
  deposit_reduced="$(pick KEEP_DEPOSIT_REDUCED "$WORK/r4.log.clean")"
  daily_rent="$(pick KEEP_DAILY_RENT "$WORK/r4.log.clean")"
  unknown_key="$(pick KEEP_UNKNOWN_KEY "$WORK/r4.log.clean")"
  set_overdue="$(pick SET_OVERDUE "$WORK/r4.log.clean")"
  lost="$(pick LOST_KEYS "$WORK/r4.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check KEEP_DEPOSIT_REDUCED 1 "$deposit_reduced" || ok=0
  check KEEP_DAILY_RENT 1 "$daily_rent" || ok=0
  check KEEP_UNKNOWN_KEY 1 "$unknown_key" || ok=0
  check SET_OVERDUE 1 "$set_overdue" || ok=0
  check LOST_KEYS 0 "$lost" || ok=0

  emit KEEP_DEPOSIT_REDUCED "$deposit_reduced" || ok=0
  emit KEEP_DAILY_RENT "$daily_rent" || ok=0
  emit KEEP_UNKNOWN_KEY "$unknown_key" || ok=0
  emit SET_OVERDUE "$set_overdue" || ok=0
  emit LOST_KEYS "$lost" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-pc-feedback.txt"
  BODY="$WORK/r5.body"
  : > "$BODY"
  case_common_headers "#3183 R5：PC 租金设定页保存反馈（共享契约 + 页面接线）"

  local page="frontend-pc/src/pages/admin/inventory/RentSetting.jsx"

  # (1) node --test：纯函数真值表 + 页面结构断言。
  (
    cd "$REPO/frontend-pc" || exit 2
    heavy node --test tests/rentSettingFeedback.test.mjs
  ) > "$WORK/r5-node.log" 2>&1
  local node_rc=$?
  strip_ansi "$WORK/r5-node.log" > "$WORK/r5-node.log.clean"
  grep -E '^# (pass|fail|tests)|^not ok' "$WORK/r5-node.log.clean" \
    | sed 's/^/# node /' | tee -a "$BODY" | tail -6

  # (2) 反馈语义 token（唯一实现 = utils/batchPricing.js）。
  local fb_out
  fb_out="$(
    cd "$REPO/frontend-pc" || exit 2
    node --input-type=module -e '
      import { batchPricingFeedback, failedIds } from "./src/utils/batchPricing.js"
      const warn = batchPricingFeedback({ data: { updated: 1, failed: [
        { id: "a", reason: "invalid_overdue_daily_fee" },
        { id: "b", reason: "not_found_or_forbidden" },
      ] } }, 3)
      const ok = batchPricingFeedback({ data: { updated: 2, failed: [] } }, 2)
      console.log("FB_WARN_LEVEL=" + (warn.level === "warning" ? 1 : 0))
      console.log("FB_WARN_TEXT_FAILED=" + (/失败 2 个/.test(warn.text) ? 1 : 0))
      console.log("FB_SUCCESS_LEVEL=" + (ok.level === "success" ? 1 : 0))
      console.log("FB_FAILED_IDS=" + failedIds({ data: { failed: [{ id: "a" }, { id: "b" }] } }).length)
    '
  )" 2>/dev/null
  local fb_warn_level fb_warn_text fb_success_level fb_failed_ids
  fb_warn_level="$(printf '%s\n' "$fb_out" | sed -n 's/^FB_WARN_LEVEL=//p' | tail -1)"
  fb_warn_text="$(printf '%s\n' "$fb_out" | sed -n 's/^FB_WARN_TEXT_FAILED=//p' | tail -1)"
  fb_success_level="$(printf '%s\n' "$fb_out" | sed -n 's/^FB_SUCCESS_LEVEL=//p' | tail -1)"
  fb_failed_ids="$(printf '%s\n' "$fb_out" | sed -n 's/^FB_FAILED_IDS=//p' | tail -1)"

  # (3) 页面接线：两处保存都经 batchPricingFeedback；两个 handler 内无裸 message.success。
  local feedback_calls raw_success
  feedback_calls="$(grep -cE 'batchPricingFeedback\(response' "$page" || true)"
  raw_success="$(python3 - "$page" <<'PY_RAW'
import sys

source = open(sys.argv[1], encoding="utf-8").read()

def handler_body(name):
    start = source.index(f"const {name} = async () => {{")
    end = source.index("\n  }\n", start)
    return source[start:end]

total = sum(handler_body(name).count("message.success")
            for name in ("handleSave", "handleSaveBatch"))
print(total)
PY_RAW
)"
  [ -n "$raw_success" ] || raw_success=1

  local ok=1
  [ "$node_rc" = "0" ] || ok=0
  check FB_WARN_LEVEL 1 "$fb_warn_level" || ok=0
  check FB_WARN_TEXT_FAILED 1 "$fb_warn_text" || ok=0
  check FB_SUCCESS_LEVEL 1 "$fb_success_level" || ok=0
  check FB_FAILED_IDS 2 "$fb_failed_ids" || ok=0
  check RENT_PAGE_FEEDBACK_CALLS 2 "$feedback_calls" || ok=0
  check RENT_PAGE_RAW_SUCCESS 0 "$raw_success" || ok=0
  check NODE_TEST_EXIT 0 "$node_rc" || ok=0

  emit FB_WARN_LEVEL "$fb_warn_level" || ok=0
  emit FB_WARN_TEXT_FAILED "$fb_warn_text" || ok=0
  emit FB_SUCCESS_LEVEL "$fb_success_level" || ok=0
  emit FB_FAILED_IDS "$fb_failed_ids" || ok=0
  emit RENT_PAGE_FEEDBACK_CALLS "$feedback_calls" || ok=0
  emit RENT_PAGE_RAW_SUCCESS "$raw_success" || ok=0
  emit NODE_TEST_EXIT "$node_rc" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r6() {
  ARTIFACT="$OUT_DIR/R6-no-silent-success.txt"
  BODY="$WORK/r6.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3183 R6：写价路径负例总括（响应成功 ⇒ 目标字段落库）"

  local rc
  run_go_test "MATRIX" '^TestPricingWriteNoSilentSuccess3183$' "$WORK/r6.log"
  rc=$?
  info "go test ./handlers -run '^TestPricingWriteNoSilentSuccess3183\$' exit=$rc"

  local cases silent neg_reported neg_unchanged
  cases="$(pick MATRIX_CASES "$WORK/r6.log.clean")"
  silent="$(pick SILENT_SUCCESS "$WORK/r6.log.clean")"
  neg_reported="$(pick NEG_FAILED_REPORTED "$WORK/r6.log.clean")"
  neg_unchanged="$(pick NEG_COLUMN_UNCHANGED "$WORK/r6.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check MATRIX_CASES 5 "$cases" || ok=0
  check SILENT_SUCCESS 0 "$silent" || ok=0
  check NEG_FAILED_REPORTED 1 "$neg_reported" || ok=0
  check NEG_COLUMN_UNCHANGED 1 "$neg_unchanged" || ok=0

  emit MATRIX_CASES "$cases" || ok=0
  emit SILENT_SUCCESS "$silent" || ok=0
  emit NEG_FAILED_REPORTED "$neg_reported" || ok=0
  emit NEG_COLUMN_UNCHANGED "$neg_unchanged" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r7() {
  ARTIFACT="$OUT_DIR/R7-docs.txt"
  BODY="$WORK/r7.body"
  : > "$BODY"
  case_common_headers "#3183 R7：文档契约（兼容层映射 / WARN / 下线 / rent-setting / UI 反馈）"

  local api_doc="docs/spec/api/api.md"
  local ui_doc="docs/spec/ui/ui.md"

  # 兼容层映射表 3 行（旧键 → 显式字段 → 写入位置）必须出现。
  # 只匹配「旧键 + 展开目标」两列都是反引号的映射行，避免撞上其它单列表格的同名键。
  local mapping_rows
  mapping_rows="$(grep -cE '^\| `(daily_rent|overdue_daily_fee|deposit)` \| `(base_daily_rate|overdue_daily_fee|deposit)` \|' "$api_doc" || true)"

  # present TOKEN PATTERN — 命中记 1、未命中记 0（文档可能多次提到同一令牌）。
  present() {
    local pattern="$1"
    if grep -qF -- "$pattern" "$2"; then printf '1\n'; else printf '0\n'; fi
  }

  local warn_token downline rent_section rent_failed ui_feedback stale
  warn_token="$(present 'WARN:LEGACY_OVERRIDES' "$api_doc")"
  downline="$(present '连续 14 天无' "$api_doc")"
  rent_section="$(present 'PUT /api/inventory/rent-setting/batch' "$api_doc")"
  rent_failed="$(present 'invalid_deposit_reduced' "$api_doc")"
  ui_feedback="$(present 'batchPricingFeedback' "$ui_doc")"
  stale="$(grep -cF '已废弃**：不消费' "$api_doc" || true)"

  [ -n "$mapping_rows" ] || mapping_rows=0
  [ -n "$stale" ] || stale=0

  local ok=1
  check DOC_COMPAT_MAPPING_ROWS 3 "$mapping_rows" || ok=0
  check DOC_WARN_TOKEN 1 "$warn_token" || ok=0
  check DOC_DOWNLINE 1 "$downline" || ok=0
  check DOC_RENT_SECTION 1 "$rent_section" || ok=0
  check DOC_RENT_FAILED 1 "$rent_failed" || ok=0
  check DOC_UI_FEEDBACK 1 "$ui_feedback" || ok=0
  check DOC_STALE_DEPRECATED_CLAIM 0 "$stale" || ok=0

  emit DOC_COMPAT_MAPPING_ROWS "$mapping_rows" || ok=0
  emit DOC_WARN_TOKEN "$warn_token" || ok=0
  emit DOC_DOWNLINE "$downline" || ok=0
  emit DOC_RENT_SECTION "$rent_section" || ok=0
  emit DOC_RENT_FAILED "$rent_failed" || ok=0
  emit DOC_UI_FEEDBACK "$ui_feedback" || ok=0
  emit DOC_STALE_DEPRECATED_CLAIM "$stale" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r8() {
  ARTIFACT="$OUT_DIR/R8-regression.txt"
  BODY="$WORK/r8.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3183 R8：受影响用例族 + go build ./... + 编译冒烟 + PC node 用例 + ESLint"

  local suite_rc build_rc smoke_rc

  run_go_test "SUITE" 'TestBatchSetInstrumentPricing|TestBatchUpdateRent|TestRentSetting|TestBatchPricing|TestPricingWriteNoSilentSuccess3183|TestGetInventoryRentSetting|TestBindErrorMessages2603' "$WORK/r8-suite.log"
  suite_rc=$?
  info "go test ./handlers -run '<受影响用例族>' exit=$suite_rc"

  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$WORK/r8-build.log" 2>&1
  build_rc=$?
  info "go build ./... exit=$build_rc"

  (
    cd "$REPO/backend" || exit 2
    heavy go test ./... -run '^$' -count=1
  ) > "$WORK/r8-smoke.log" 2>&1
  smoke_rc=$?
  strip_ansi "$WORK/r8-smoke.log" > "$WORK/r8-smoke.log.clean"
  info "go test ./... -run '^$' (compile smoke) exit=$smoke_rc"

  local node_rc eslint_rc
  (
    cd "$REPO/frontend-pc" || exit 2
    heavy node --test tests/rentSettingFeedback.test.mjs tests/batchPricing.test.mjs
  ) > "$WORK/r8-node.log" 2>&1
  node_rc=$?
  grep -E '^# (pass|fail)' "$WORK/r8-node.log" | sed 's/^/# node /' | tee -a "$BODY" | tail -4

  (
    cd "$REPO/frontend-pc" || exit 2
    heavy npx eslint src/utils/batchPricing.js src/pages/admin/inventory/RentSetting.jsx
  ) > "$WORK/r8-eslint.log" 2>&1
  eslint_rc=$?
  strip_ansi "$WORK/r8-eslint.log" > "$WORK/r8-eslint.log.clean"
  grep -E 'error|warning' "$WORK/r8-eslint.log.clean" | sed 's/^/# eslint /' | tee -a "$BODY" | tail -6

  local ok=1
  [ "$suite_rc" = "0" ] || ok=0
  [ "$build_rc" = "0" ] || ok=0
  [ "$smoke_rc" = "0" ] || ok=0
  [ "$node_rc" = "0" ] || ok=0
  [ "$eslint_rc" = "0" ] || ok=0
  check REG_SUITE_EXIT 0 "$suite_rc" || ok=0
  check BUILD_EXIT 0 "$build_rc" || ok=0
  check COMPILE_SMOKE_EXIT 0 "$smoke_rc" || ok=0
  check NODE_TEST_EXIT 0 "$node_rc" || ok=0
  check ESLINT_EXIT 0 "$eslint_rc" || ok=0

  emit REG_SUITE_EXIT "$suite_rc" || ok=0
  emit BUILD_EXIT "$build_rc" || ok=0
  emit COMPILE_SMOKE_EXIT "$smoke_rc" || ok=0
  emit NODE_TEST_EXIT "$node_rc" || ok=0
  emit ESLINT_EXIT "$eslint_rc" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

# --- 逐行执行 -----------------------------------------------------------------
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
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
  [ "$FINISH_RC" = "0" ] || exit "$FINISH_RC"
done

exit 0
