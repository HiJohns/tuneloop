#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3198.sh — evidence runner for #3198
#   单条 `PUT /api/instruments/:id`（`UpdateInstrument`）写 `pricing` / `deposit` /
#   `base_daily_rate` 后同名 `pricing_overrides` 仍生效（#3193 拆出的验收缺口）。
#
# 用法：bash scripts/verify-3198.sh <r1|r2|r3|r4|r5|r6> [<row> ...]
#   r1  docs/evidence/3198/R1-pricing-key-clears-override.txt
#       单条 PUT 以 `pricing.overdue_daily_fee` 写入 → 同名 override 被删除，
#       未提及键（deposit_reduced / legacy_key）保留。
#       → SH_HTTP / SH_OVERRIDE_BEFORE / SH_OVERRIDE_LEFT / SH_PRICING_OVERDUE
#         / SH_KEEP_DEPOSIT_REDUCED / SH_KEEP_LEGACY
#   r2  docs/evidence/3198/R2-unmentioned-override-kept.txt
#       未提及的 override 键不删除（无隐式删除；`pricing` 仍是整体覆盖语义）。
#       → UNM_OVERRIDE_OVERDUE / UNM_OVERRIDE_SHIPPING / UNM_PRICING_OVERDUE_ABSENT
#   r3  docs/evidence/3198/R3-base-and-deposit-clears-override.txt
#       `base_daily_rate` / `deposit` 两条权威写入同样清理同名键（`daily_rent`
#       / `deposit`），未提及键保留。
#       → BR_OVERRIDE_LEFT / BR_BASE_CENTS / BR_KEEP_DEPOSIT_REDUCED
#         / DEP_OVERRIDE_LEFT / DEP_KEEP_LEGACY / DEP_PRICING_DEPOSIT
#   r4  docs/evidence/3198/R4-read-path-parity.txt
#       写前/写后经生产读入口 `GET /api/instruments/:id/pricing-v2` 回读，
#       验证「写入值 = 生效值」（修前写后仍为旧 override 3300 分）。
#       → READ_BEFORE_CENTS / READ_AFTER_CENTS / STALE_AFTER
#   r5  docs/evidence/3198/R5-docs.txt
#       文档契约：§5.5.2 补「写入权威位置即删除同名键」+ 键映射 + 损坏输入的 500。
#       → DOC_WRITE_CLEARS_SAME_NAME / DOC_SINGLE_PATH_KEYS / DOC_ERROR_ROW
#         / DOC_CONTRADICTION
#   r6  docs/evidence/3198/R6-regression.txt
#       受影响用例族（单条更新 / 押金 / 批量设价 / 租金设定 + 本单四例）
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
      echo "usage: bash scripts/verify-3198.sh <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3198.sh <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3198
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
FIX_COMMIT_PIN="7d86feec4f21f2d4a5ebc78dfd44b1785ba93fdc"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3136/#3156/#3193 同口径的 15433 实例），绝不连开发库。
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
# 改动（与 #3139/#3156/#3193 同口径）。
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

# pick NAME LOGFILE [DEFAULT] — 取用例最后一次输出的 `#3198 … NAME=<int>`。
pick() {
  local name="$1" file="$2" fallback="${3:--1}" value
  value="$(grep -E '^#3198 ' "$file" 2>/dev/null     | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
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
  ARTIFACT="$OUT_DIR/R1-pricing-key-clears-override.txt"
  BODY="$WORK/r1.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3198 R1：单条 PUT 写 pricing.overdue_daily_fee 即清理同名 override"

  local rc
  run_go_test "PRICING" '^TestUpdateInstrumentPricingClearsOverride3198$' "$WORK/r1.log"
  rc=$?
  info "go test ./handlers -run '^TestUpdateInstrumentPricingClearsOverride3198\$' exit=$rc"

  local http_code before left pricing_overdue keep_deposit keep_legacy
  http_code="$(pick SH_HTTP "$WORK/r1.log.clean")"
  before="$(pick SH_OVERRIDE_BEFORE "$WORK/r1.log.clean")"
  left="$(pick SH_OVERRIDE_LEFT "$WORK/r1.log.clean")"
  pricing_overdue="$(pick SH_PRICING_OVERDUE "$WORK/r1.log.clean")"
  keep_deposit="$(pick SH_KEEP_DEPOSIT_REDUCED "$WORK/r1.log.clean")"
  keep_legacy="$(pick SH_KEEP_LEGACY "$WORK/r1.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check SH_HTTP 200 "$http_code" || ok=0
  check SH_OVERRIDE_BEFORE 33 "$before" || ok=0
  check SH_OVERRIDE_LEFT 0 "$left" || ok=0
  check SH_PRICING_OVERDUE 150 "$pricing_overdue" || ok=0
  check SH_KEEP_DEPOSIT_REDUCED 1 "$keep_deposit" || ok=0
  check SH_KEEP_LEGACY 1 "$keep_legacy" || ok=0

  emit SH_HTTP "$http_code" || ok=0
  emit SH_OVERRIDE_BEFORE "$before" || ok=0
  emit SH_OVERRIDE_LEFT "$left" || ok=0
  emit SH_PRICING_OVERDUE "$pricing_overdue" || ok=0
  emit SH_KEEP_DEPOSIT_REDUCED "$keep_deposit" || ok=0
  emit SH_KEEP_LEGACY "$keep_legacy" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r2() {
  ARTIFACT="$OUT_DIR/R2-unmentioned-override-kept.txt"
  BODY="$WORK/r2.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3198 R2：未提及的 override 键不删除（无隐式删除）"

  local rc
  run_go_test "UNMENTIONED" '^TestUpdateInstrumentUnmentionedOverrideKept3198$' "$WORK/r2.log"
  rc=$?
  info "go test ./handlers -run '^TestUpdateInstrumentUnmentionedOverrideKept3198\$' exit=$rc"

  local override_overdue override_shipping pricing_absent
  override_overdue="$(pick UNM_OVERRIDE_OVERDUE "$WORK/r2.log.clean")"
  override_shipping="$(pick UNM_OVERRIDE_SHIPPING "$WORK/r2.log.clean")"
  pricing_absent="$(pick UNM_PRICING_OVERDUE_ABSENT "$WORK/r2.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check UNM_OVERRIDE_OVERDUE 33 "$override_overdue" || ok=0
  check UNM_OVERRIDE_SHIPPING 20 "$override_shipping" || ok=0
  check UNM_PRICING_OVERDUE_ABSENT 1 "$pricing_absent" || ok=0

  emit UNM_OVERRIDE_OVERDUE "$override_overdue" || ok=0
  emit UNM_OVERRIDE_SHIPPING "$override_shipping" || ok=0
  emit UNM_PRICING_OVERDUE_ABSENT "$pricing_absent" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r3() {
  ARTIFACT="$OUT_DIR/R3-base-and-deposit-clears-override.txt"
  BODY="$WORK/r3.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3198 R3：base_daily_rate（→daily_rent）与 deposit 写入同样清理同名键"

  local rc
  run_go_test "BASEDEP" '^TestUpdateInstrumentBaseRateAndDepositClearsOverride3198$' "$WORK/r3.log"
  rc=$?
  info "go test ./handlers -run '^TestUpdateInstrumentBaseRateAndDepositClearsOverride3198\$' exit=$rc"

  local br_left br_base br_keep_dep dep_left dep_keep_legacy dep_pricing_deposit
  br_left="$(pick BR_OVERRIDE_LEFT "$WORK/r3.log.clean")"
  br_base="$(pick BR_BASE_CENTS "$WORK/r3.log.clean")"
  br_keep_dep="$(pick BR_KEEP_DEPOSIT_REDUCED "$WORK/r3.log.clean")"
  dep_left="$(pick DEP_OVERRIDE_LEFT "$WORK/r3.log.clean")"
  dep_keep_legacy="$(pick DEP_KEEP_LEGACY "$WORK/r3.log.clean")"
  dep_pricing_deposit="$(pick DEP_PRICING_DEPOSIT "$WORK/r3.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check BR_OVERRIDE_LEFT 0 "$br_left" || ok=0
  check BR_BASE_CENTS 15000 "$br_base" || ok=0
  check BR_KEEP_DEPOSIT_REDUCED 1 "$br_keep_dep" || ok=0
  check DEP_OVERRIDE_LEFT 0 "$dep_left" || ok=0
  check DEP_KEEP_LEGACY 1 "$dep_keep_legacy" || ok=0
  check DEP_PRICING_DEPOSIT 500 "$dep_pricing_deposit" || ok=0

  emit BR_OVERRIDE_LEFT "$br_left" || ok=0
  emit BR_BASE_CENTS "$br_base" || ok=0
  emit BR_KEEP_DEPOSIT_REDUCED "$br_keep_dep" || ok=0
  emit DEP_OVERRIDE_LEFT "$dep_left" || ok=0
  emit DEP_KEEP_LEGACY "$dep_keep_legacy" || ok=0
  emit DEP_PRICING_DEPOSIT "$dep_pricing_deposit" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r4() {
  ARTIFACT="$OUT_DIR/R4-read-path-parity.txt"
  BODY="$WORK/r4.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3198 R4：写前/写后 pricing-v2 生效值对照（写入值 = 生效值）"

  local rc
  run_go_test "PARITY" '^TestUpdateInstrumentPricingReadPathParity3198$' "$WORK/r4.log"
  rc=$?
  info "go test ./handlers -run '^TestUpdateInstrumentPricingReadPathParity3198\$' exit=$rc"

  local before after stale
  before="$(pick READ_BEFORE_CENTS "$WORK/r4.log.clean")"
  after="$(pick READ_AFTER_CENTS "$WORK/r4.log.clean")"
  stale="$(pick STALE_AFTER "$WORK/r4.log.clean")"

  local ok=1
  [ "$rc" = "0" ] || ok=0
  check READ_BEFORE_CENTS 3300 "$before" || ok=0
  check READ_AFTER_CENTS 15000 "$after" || ok=0
  check STALE_AFTER 0 "$stale" || ok=0

  emit READ_BEFORE_CENTS "$before" || ok=0
  emit READ_AFTER_CENTS "$after" || ok=0
  emit STALE_AFTER "$stale" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r5() {
  ARTIFACT="$OUT_DIR/R5-docs.txt"
  BODY="$WORK/r5.body"
  : > "$BODY"
  case_common_headers "#3198 R5：api.md §5.5.2 补「写入权威位置即删除同名键」+ 键映射 + 500 错误行"

  local api_doc="docs/spec/api/api.md"
  local section="$WORK/api-5.5.2.md"

  # 只审 §5.5.2 小节（`### 5.5.2` 到下一个 `### `），避免其它章节的表述误判。
  awk '/^### 5\.5\.2 /{flag=1} flag && /^### / && !/^### 5\.5\.2 /{flag=0} flag' "$api_doc" > "$section"

  local clears same_name keys_daily keys_dep single_path error_row contradictions
  clears="$(grep -cF '写入权威位置即删除 `pricing_overrides` 的同名键' "$section" || true)"
  same_name="$(grep -cF 'pricing_overrides` 的同名键' "$section" || true)"
  keys_daily="$(grep -cE 'pricing_overrides\.daily_rent' "$section" || true)"
  keys_dep="$(grep -cE 'pricing_overrides\.deposit' "$section" || true)"
  error_row="$(grep -cF 'pricing_overrides 内容损坏，无法清理同名键（拒绝静默覆盖）' "$section" || true)"
  contradictions="$(grep -cE '不清理同名键|不删除同名键' "$section" || true)"

  single_path=0
  if [ "${keys_daily:-0}" -ge 1 ] && [ "${keys_dep:-0}" -ge 1 ]; then
    single_path=1
  fi

  [ -n "$clears" ] || clears=0
  [ -n "$same_name" ] || same_name=0
  [ -n "$keys_daily" ] || keys_daily=0
  [ -n "$keys_dep" ] || keys_dep=0
  [ -n "$error_row" ] || error_row=0
  [ -n "$contradictions" ] || contradictions=0

  info "§5.5.2 行数=$(wc -l < "$section") clears=$clears same_name=$same_name keys_daily=$keys_daily keys_dep=$keys_dep error_row=$error_row contradictions=$contradictions"

  local ok=1
  check DOC_WRITE_CLEARS_SAME_NAME 1 "$clears" || ok=0
  check DOC_SINGLE_PATH_KEYS 1 "$single_path" || ok=0
  check DOC_ERROR_ROW 1 "$error_row" || ok=0
  check DOC_CONTRADICTION 0 "$contradictions" || ok=0

  emit DOC_WRITE_CLEARS_SAME_NAME "$clears" || ok=0
  emit DOC_SINGLE_PATH_KEYS "$single_path" || ok=0
  emit DOC_ERROR_ROW "$error_row" || ok=0
  emit DOC_CONTRADICTION "$contradictions" || ok=0
  [ "$ok" = "1" ] || MODE_FAIL=1
}

row_r6() {
  ARTIFACT="$OUT_DIR/R6-regression.txt"
  BODY="$WORK/r6.body"
  : > "$BODY"
  test_db_env
  case_common_headers "#3198 R6：受影响用例族 + go build ./... + 编译冒烟"

  local suite_rc build_rc smoke_rc

  run_go_test "SUITE" 'TestUpdateInstrument|TestBatchSetInstrumentPricing|TestRentBatch|TestBatchUpdateRent' "$WORK/r6-suite.log"
  suite_rc=$?
  info "go test ./handlers -run '<单条更新 / 押金 / 批量设价 / 租金设定 + 本单四例>' exit=$suite_rc"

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
