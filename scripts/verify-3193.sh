#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3193.sh — evidence runner for #3193
#   `PUT /api/inventory/rent-setting/batch` 的「按键合并」与「逾期回退日租」
#   写入口径冲突（#3183 拆出的验收缺口）：回退即清理同名 override。
#
# 用法：bash scripts/verify-3193.sh <r1|r2|r3|r4|r5|r6> [<row> ...]
#   r1  docs/evidence/3193/R1-fallback-clears-override.txt
#       回退（`overdue == 0 && daily_rent > 0`）：回退值落 `pricing.overdue_daily_fee`，
#       同名 override 被删除，未提及键（deposit_reduced / legacy_key）保留。
#       → FB_UPDATED / FB_FAILED / FB_OVERRIDE_BEFORE / FB_OVERRIDE_LEFT
#         / FB_PRICING_OVERDUE / FB_KEEP_DEPOSIT_REDUCED / FB_KEEP_LEGACY_KEY
#   r2  docs/evidence/3193/R2-explicit-overdue-keeps-override.txt
#       显式 `overdue_daily_fee > 0` 仍写同名 override（回退清理不得误伤显式写入）。
#       → EX_UPDATED / EX_PRICING_OVERDUE / EX_OVERRIDE_OVERDUE / EX_OVERRIDE_PRESENT
#   r3  docs/evidence/3193/R3-unmentioned-overdue-kept.txt
#       未提及（`daily_rent` 未提供且 `overdue == 0`）不写不删。
#       → UNM_UPDATED / UNM_OVERRIDE_OVERDUE / UNM_PRICING_OVERDUE_ABSENT
#   r4  docs/evidence/3193/R4-read-path-parity.txt
#       写前/写后经 `GET /api/instruments/:id/pricing-v2` 与
#       `GET /api/inventory/rent-setting` 两个真实读入口回读，验证分叉消失。
#       → READ_BEFORE_OVERDUE_CENTS / LIST_BEFORE_YUAN / READ_AFTER_OVERDUE_CENTS
#         / READ_AFTER_BASE_CENTS / LIST_AFTER_YUAN / STALE_READ_AFTER
#   r5  docs/evidence/3193/R5-docs.txt
#       文档契约：§5.6.4 补「回退即清理同名键 + 未提及键保留」，删除无条件的
#       「不引入隐式删除」表述，与 §5.6.2 交叉引用。
#       → DOC_FALLBACK_CLEAR_RULE / DOC_UNMENTIONED_KEEP / DOC_SAME_NAME_RULE
#         / DOC_STALE_UNCONDITIONAL
#   r6  docs/evidence/3193/R6-regression.txt
#       受影响用例族（#2444 三例 / TestBatchUpdateRent / #3183 两条 / 本单四例）
#       + `go build ./...` + 编译冒烟。
#       → REG_SUITE_EXIT / BUILD_EXIT / COMPILE_SMOKE_EXIT
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact。**兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：
#     生成证据时按 r1→r6 顺序跑完，再跑一遍即可全绿；gate 内各条 affected-cmd 在
#     artifact 已提交的状态下逐条执行，各自 exit 0。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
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
    r[1-6]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3193.sh <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3193.sh <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3193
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
FIX_COMMIT_PIN="20fe5bb89f9998bb932bcb8bd374a52eed34833a"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3136/#3156/#3183 同口径的 15433 实例），绝不连开发库。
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
# 改动（与 #3139/#3156/#3183 同口径）。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3193 … NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -E '^#3193 ' "$file" 2>/dev/null     | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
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
  ARTIFACT="$OUT_DIR/R1-fallback-clears-override.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3193 R1：逾期回退即清理同名 override（未提及键保留）"

  local rc
  run_go_test "FALLBACK" '^TestRentBatchFallbackClearsOverride3193$' "$WORK/r1.log"
  rc=$?
  info "go test ./handlers -run '^TestRentBatchFallbackClearsOverride3193\$' exit=$rc"

  local updated failed before left pricing_overdue keep_deposit keep_legacy
  updated="$(pick FB_UPDATED "$WORK/r1.log.clean")"
  failed="$(pick FB_FAILED "$WORK/r1.log.clean")"
  before="$(pick FB_OVERRIDE_BEFORE "$WORK/r1.log.clean")"
  left="$(pick FB_OVERRIDE_LEFT "$WORK/r1.log.clean")"
  pricing_overdue="$(pick FB_PRICING_OVERDUE "$WORK/r1.log.clean")"
  keep_deposit="$(pick FB_KEEP_DEPOSIT_REDUCED "$WORK/r1.log.clean")"
  keep_legacy="$(pick FB_KEEP_LEGACY_KEY "$WORK/r1.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check FB_UPDATED 1 "$updated" || ok=0
  check FB_FAILED 0 "$failed" || ok=0
  check FB_OVERRIDE_BEFORE 33 "$before" || ok=0
  check FB_OVERRIDE_LEFT 0 "$left" || ok=0
  check FB_PRICING_OVERDUE 150 "$pricing_overdue" || ok=0
  check FB_KEEP_DEPOSIT_REDUCED 1 "$keep_deposit" || ok=0
  check FB_KEEP_LEGACY_KEY 1 "$keep_legacy" || ok=0

  emit FB_UPDATED "$updated" || ok=0
  emit FB_FAILED "$failed" || ok=0
  emit FB_OVERRIDE_BEFORE "$before" || ok=0
  emit FB_OVERRIDE_LEFT "$left" || ok=0
  emit FB_PRICING_OVERDUE "$pricing_overdue" || ok=0
  emit FB_KEEP_DEPOSIT_REDUCED "$keep_deposit" || ok=0
  emit FB_KEEP_LEGACY_KEY "$keep_legacy" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-explicit-overdue-keeps-override.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3193 R2：显式 overdue_daily_fee 仍写同名 override"

  local rc
  run_go_test "EXPLICIT" '^TestRentBatchExplicitOverdueKeepsOverride3193$' "$WORK/r2.log"
  rc=$?
  info "go test ./handlers -run '^TestRentBatchExplicitOverdueKeepsOverride3193\$' exit=$rc"

  local updated pricing_overdue override_overdue present
  updated="$(pick EX_UPDATED "$WORK/r2.log.clean")"
  pricing_overdue="$(pick EX_PRICING_OVERDUE "$WORK/r2.log.clean")"
  override_overdue="$(pick EX_OVERRIDE_OVERDUE "$WORK/r2.log.clean")"
  present="$(pick EX_OVERRIDE_PRESENT "$WORK/r2.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check EX_UPDATED 1 "$updated" || ok=0
  check EX_PRICING_OVERDUE 20 "$pricing_overdue" || ok=0
  check EX_OVERRIDE_OVERDUE 20 "$override_overdue" || ok=0
  check EX_OVERRIDE_PRESENT 1 "$present" || ok=0

  emit EX_UPDATED "$updated" || ok=0
  emit EX_PRICING_OVERDUE "$pricing_overdue" || ok=0
  emit EX_OVERRIDE_OVERDUE "$override_overdue" || ok=0
  emit EX_OVERRIDE_PRESENT "$present" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-unmentioned-overdue-kept.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3193 R3：未提及 overdue 不写不删（无隐式删除）"

  local rc
  run_go_test "UNMENTIONED" '^TestRentBatchUnmentionedOverdueKept3193$' "$WORK/r3.log"
  rc=$?
  info "go test ./handlers -run '^TestRentBatchUnmentionedOverdueKept3193\$' exit=$rc"

  local updated override_overdue pricing_absent
  updated="$(pick UNM_UPDATED "$WORK/r3.log.clean")"
  override_overdue="$(pick UNM_OVERRIDE_OVERDUE "$WORK/r3.log.clean")"
  pricing_absent="$(pick UNM_PRICING_OVERDUE_ABSENT "$WORK/r3.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check UNM_UPDATED 1 "$updated" || ok=0
  check UNM_OVERRIDE_OVERDUE 33 "$override_overdue" || ok=0
  check UNM_PRICING_OVERDUE_ABSENT 1 "$pricing_absent" || ok=0

  emit UNM_UPDATED "$updated" || ok=0
  emit UNM_OVERRIDE_OVERDUE "$override_overdue" || ok=0
  emit UNM_PRICING_OVERDUE_ABSENT "$pricing_absent" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r4() {
  ARTIFACT="$OUT_DIR/R4-read-path-parity.txt"
  BODY="$WORK/r4.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3193 R4：写前/写后 pricing-v2 与租金设定列表读数一致"

  local rc
  run_go_test "PARITY" '^TestRentBatchFallbackReadPathParity3193$' "$WORK/r4.log"
  rc=$?
  info "go test ./handlers -run '^TestRentBatchFallbackReadPathParity3193\$' exit=$rc"

  local read_before list_before read_after base_after list_after stale
  read_before="$(pick READ_BEFORE_OVERDUE_CENTS "$WORK/r4.log.clean")"
  list_before="$(pick LIST_BEFORE_YUAN "$WORK/r4.log.clean")"
  read_after="$(pick READ_AFTER_OVERDUE_CENTS "$WORK/r4.log.clean")"
  base_after="$(pick READ_AFTER_BASE_CENTS "$WORK/r4.log.clean")"
  list_after="$(pick LIST_AFTER_YUAN "$WORK/r4.log.clean")"
  stale="$(pick STALE_READ_AFTER "$WORK/r4.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check READ_BEFORE_OVERDUE_CENTS 3300 "$read_before" || ok=0
  check LIST_BEFORE_YUAN 120 "$list_before" || ok=0
  check READ_AFTER_OVERDUE_CENTS 15000 "$read_after" || ok=0
  check READ_AFTER_BASE_CENTS 15000 "$base_after" || ok=0
  check LIST_AFTER_YUAN 150 "$list_after" || ok=0
  check STALE_READ_AFTER 0 "$stale" || ok=0

  emit READ_BEFORE_OVERDUE_CENTS "$read_before" || ok=0
  emit LIST_BEFORE_YUAN "$list_before" || ok=0
  emit READ_AFTER_OVERDUE_CENTS "$read_after" || ok=0
  emit READ_AFTER_BASE_CENTS "$base_after" || ok=0
  emit LIST_AFTER_YUAN "$list_after" || ok=0
  emit STALE_READ_AFTER "$stale" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-docs.txt"
  BODY="$WORK/r5.body"
  : > "$BODY"
  case_common_headers "#3193 R5：api.md §5.6.4 补回退即清理 + 未提及键保留 + §5.6.2 交叉引用"

  local api_doc="docs/spec/api/api.md"
  local fallback_rule unmentioned_keep same_name_rule stale

  fallback_rule="$(grep -cE '^[[:space:]]*- \*\*回退即清理' "$api_doc" || true)"
  unmentioned_keep="$(grep -cF '未提及的键（`deposit_reduced`、历史未知键）全部保留' "$api_doc" || true)"
  same_name_rule="$(grep -cF '§5.6.2「显式设置优先' "$api_doc" || true)"
  stale="$(grep -cF '本接口不引入隐式删除' "$api_doc" || true)"

  [ -n "$fallback_rule" ] || fallback_rule=0
  [ -n "$unmentioned_keep" ] || unmentioned_keep=0
  [ -n "$same_name_rule" ] || same_name_rule=0
  [ -n "$stale" ] || stale=0

  local ok=1
  check DOC_FALLBACK_CLEAR_RULE 1 "$fallback_rule" || ok=0
  check DOC_UNMENTIONED_KEEP 1 "$unmentioned_keep" || ok=0
  check DOC_SAME_NAME_RULE 1 "$same_name_rule" || ok=0
  check DOC_STALE_UNCONDITIONAL 0 "$stale" || ok=0

  emit DOC_FALLBACK_CLEAR_RULE "$fallback_rule" || ok=0
  emit DOC_UNMENTIONED_KEEP "$unmentioned_keep" || ok=0
  emit DOC_SAME_NAME_RULE "$same_name_rule" || ok=0
  emit DOC_STALE_UNCONDITIONAL "$stale" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r6() {
  ARTIFACT="$OUT_DIR/R6-regression.txt"
  BODY="$WORK/r6.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3193 R6：受影响用例族 + go build ./... + 编译冒烟"

  local suite_rc build_rc smoke_rc

  run_go_test "SUITE" 'TestBatchUpdateRent|TestRentSetting|TestRentBatch|TestBatchSetInstrumentPricing' "$WORK/r6-suite.log"
  suite_rc=$?
  info "go test ./handlers -run '<rent-setting / batch-pricing 用例族>' exit=$suite_rc"

  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$WORK/r6-build.log" 2>&1
  build_rc=$?
  info "go build ./... exit=$build_rc"

  (
    cd "$REPO/backend" || exit 2
    heavy go test ./... -run '^$' -count=1
  ) > "$WORK/r6-smoke.log" 2>&1
  smoke_rc=$?
  strip_ansi "$WORK/r6-smoke.log" > "$WORK/r6-smoke.log.clean"
  info "go test ./... -run '^$' (compile smoke) exit=$smoke_rc"

  local ok=1
  [ "$suite_rc" = "0" ] || ok=0
  [ "$build_rc" = "0" ] || ok=0
  [ "$smoke_rc" = "0" ] || ok=0
  check REG_SUITE_EXIT 0 "$suite_rc" || ok=0
  check BUILD_EXIT 0 "$build_rc" || ok=0
  check COMPILE_SMOKE_EXIT 0 "$smoke_rc" || ok=0

  emit REG_SUITE_EXIT "$suite_rc" || ok=0
  emit BUILD_EXIT "$build_rc" || ok=0
  emit COMPILE_SMOKE_EXIT "$smoke_rc" || ok=0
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
