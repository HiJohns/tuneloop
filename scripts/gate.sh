#!/usr/bin/env bash
# gate.sh — 全量 gate 的唯一入口（#3315）。默认包级串行（`-p 1`），
# handlers 可按 worker（测试进程）分片并行（#3340）。
#
# 为什么曾经固定串行（不要退回）：
#   handlers 的 TestMain 会克隆模板库、并在运行期 DROP 自己的 run 库
#   （backend/handlers/main_test.go 的 resolveTestDBName / TestMain），而
#   services / database 的 scratch 用例解析同一个 run 库名
#   （backend/services/testdb_2949_test.go 的 serviceTestDBName2949：
#    TUNELOOP_TEST_DB → TUNELOOP_DB → tuneloop）。两路并行时两个包同时连
#   同一个库，DROP/CREATE 会把对方连接 FORCE 断开（SQLSTATE 57P01），或互相
#   清表 → 偶发红、无法归因。
#
# #3340 之后：`handlers` 是**唯一**支持并行的包，且并发单位是**测试进程**
#   （每个分片进程一个独立 run 库 `<base>_w<k>`，`backend/handlers/main_test.go`
#   的 TUNELOOP_TEST_WORKER）；非 handlers 包在**全部分片结束后**按
#   `GATE_GO_PARALLEL` 串行执行（services / database 的 scratch 用例与 worker 0
#   共用 base 库，而 worker 0 会 `DROP DATABASE ... WITH (FORCE)`；并发会切断
#   对方连接 → SQLSTATE 57P01）。
#   分片进程用 `-v` 纯文本（**不是** `-json`），保持 `ok|FAIL <pkg> <sec>s` /
#   `--- FAIL:` / `panic:` 这些下游解析契约（batch-gate.sh、gate-wave 分诊）。
#   `GATE_HANDLERS_SHARDS=1` 一键回退到与 #3315 逐字相同的串行命令。
#
# #3357（V3.1 Step 1）新增，默认行为不变：
#   * `--scope changed|all`：`changed` 是**单 Issue 实现期反馈档**（L1），
#     `all`（默认）逐字保留既有全量命令与 L3 语义。`changed` 不接 P5 / 批次 /
#     波次（`changed_p5_wiring: follow-up`，HiJohns/opencode#469）。
#   * TIA 三态：`complete` / `conservative`（根包扩大）/ `incomplete`
#     （backend 下非 Go / go.mod / 无法归属的 *.go → 必须升级 L3）。
#   * 结果模型：`status + level + required_level + decision_status + assurance`
#     + `combination_assurance`。`PASS` 只代表本次选定测试通过。
#   * Execution Evidence v1（`--evidence-out`，默认不写）+ Applicability v0
#     （`scripts/gate-applicability.sh`）。
#   * VaaS 边界：`--decision FILE`（`scripts/verify-request.sh` 生产）。无 decision
#     的执行是 ad-hoc：`formal=false` + `decision_status=UNVERIFIED`，不产生正式
#     证据。`--owner-override FILE` 生成独立、可追溯的证据。
#   * L3 单飞：执行路径自持 repo 级 `flock`（`GATE_LOCK_DIR`，超时
#     `GATE_L3_LOCK_TIMEOUT` → exit 75）。`--print` / L0 不取锁。
#   * Join 去重：**需要 `--evidence-out`** 才参与 Join（无证据可引用的调用一律
#     执行，避免静默跳过）。相同 fingerprint 的并发请求订阅 leader 执行
#     （`GATE_JOIN=joined|reused|takeover`）。
#
# 不加锁：调用方负责 host 锁（heavy-run.sh / gate-run.sh / batch-gate.sh 的外层
#   timeout）。本脚本的 flock 是 **repo 级 gate 锁**（#3357 D4），与 host scope 锁
#   不同文件、不同语义；加锁顺序恒为 host → repo，无反向获取。
#
# Usage:
#   bash scripts/gate.sh --print         # 只输出确定性计划（不跑测试、不连库）
#   bash scripts/gate.sh --selftest      # 离线自测（fake GO_BIN + fixture）
#   bash scripts/gate.sh --static-only   # 只跑静态守卫前置阶段（#3473）
#   bash scripts/gate.sh [--stream] [--log FILE]
#                                        # 执行全量；stdout 输出机器可读 token
#   --scope all|changed  测试范围（默认 all；等价 GATE_SCOPE）
#   --base REF           changed 的基线（优先于 GATE_BASE）。缺省
#                        `git merge-base HEAD origin/main`，不可解析 → exit 2。
#   --evidence-out FILE  写 gate-evidence-v1（默认不写；也支持 GATE_EVIDENCE_OUT）
#   --decision FILE      verification-decision-v1（也支持 GATE_DECISION）
#   --owner-override FILE owner-override-v1（也支持 GATE_OWNER_OVERRIDE）
#   --stream  被测命令的输出同时写 stdout（tee 到 --log），供波次分诊解析
#             `--- FAIL:`；不带 --stream 时 stdout 只有 token。
#
# Budget report（每次执行结束都输出；口径见 docs/ops/gate-wave-budget.md）:
#   SLOWEST_PKG / SLOWEST_PKG_SEC / GATE_BUDGET_LIMIT_SEC / BUDGET_MARGIN_PCT
#   BUDGET_OK=1|0。BUDGET_OK=0 时 stderr 追加 WARN:GATE_BUDGET_TIGHT（只告警，
#   不改变退出码）。耗时只从被测命令的 `ok|FAIL <pkg> <秒>s` 汇总行推导。
#
# Env:
#   GATE_GO_PARALLEL      默认 1。仅用于诊断；正常路径不得改动（改动必须回 Issue）。
#   GATE_TIMEOUT          默认 30m（go test -timeout）。必须带单位 Ns/Nm/Nh；
#                         无法折算为 ≥1 整数秒 → ERROR:GATE_TIMEOUT_INVALID + exit 2。
#   GATE_BUDGET_TIGHT_PCT 默认 60。最慢包占比 ≥ 该百分比时 BUDGET_OK=0。
#   GATE_HANDLERS_SHARDS  handlers 分片数请求值；缺省用本文件默认值（见 D2 规则）。
#   GATE_HANDLERS_SHARDS_DEFAULT  覆盖内置默认值（仅自测/诊断用）。
#   GATE_SHARD_MIN_MEM_MB  每 worker 内存下限，用于 clamp 有效分片数。默认值由
#                          R1 实测峰值派生（见 docs/ops/test-db-lifecycle.md）。
#   GATE_MEM_AVAILABLE_MB / GATE_NPROC  仅覆盖容量探测（自测/诊断用）。
#   GATE_TEST_DIR         分片用例名扫描目录（相对仓库根，默认 backend/handlers）。
#   GO_BIN                go 可执行文件（默认 go；自测用 fake）。
#   GATE_SCOPE / GATE_BASE / GATE_EVIDENCE_OUT / GATE_DECISION / GATE_OWNER_OVERRIDE
#                         `--scope` 等参数的 env 等价形式（CLI 优先）。
#   GATE_STATIC_GUARDS    默认 1：执行静态守卫前置阶段（scripts/run-static-guards.sh）。
#                         仅接受 0|1；0 是显式逃生门（打印 STATIC_GUARDS_ENABLED=0）；
#                         其它值 → ERROR:GATE_STATIC_GUARDS_INVALID + exit 2。
#   GATE_L1_MAX_PACKAGES  changed 档选中包上限（默认 8）；超限升级 L3，不删包。
#   GATE_L3_LOCK_TIMEOUT  repo gate 锁等待上限（默认 3600s）；超时 exit 75。
#   GATE_LOCK_DIR         锁目录（默认 ${OPENCODE_STATE_DIR:-...}/opencode/locks）。
#   GATE_TIME_BIN         RSS 观测用 GNU time（默认 /usr/bin/time；缺失 → none/0）。
#   GATE_PG_CONN_CMD      PG 连接数观测命令（未配置 → PG_CONNECTIONS=none）。
#
# Exit: 被测命令的退出码；参数或预算非法 2；gate 锁等待超时 75。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PARALLEL="${GATE_GO_PARALLEL:-1}"
TIMEOUT="${GATE_TIMEOUT:-30m}"
TIGHT_PCT="${GATE_BUDGET_TIGHT_PCT:-60}"
LOG=""
PRINT_ONLY=0
STREAM=0
SELFTEST=0
STATIC_ONLY=0
GATE_STATIC_GUARDS="${GATE_STATIC_GUARDS:-1}"

SCOPE_REQ="${GATE_SCOPE:-all}"
BASE_OPT="${GATE_BASE:-}"
EVIDENCE_OUT="${GATE_EVIDENCE_OUT:-}"
DECISION_FILE="${GATE_DECISION:-}"
OVERRIDE_FILE="${GATE_OWNER_OVERRIDE:-}"
L1_MAX_PKGS="${GATE_L1_MAX_PACKAGES:-8}"
LOCK_TIMEOUT="${GATE_L3_LOCK_TIMEOUT:-3600}"
LOCK_DIR_ENV="${GATE_LOCK_DIR:-}"
TIME_BIN="${GATE_TIME_BIN:-/usr/bin/time}"
PG_CONN_CMD="${GATE_PG_CONN_CMD:-}"

# #3340 D2: 默认分片数。收益规则（15% 下限 + 失败集合差分 0 + 零 57P01）在 R1/R2
# 证据里判定；当前默认取 2（nproc 上限 2，实测见 docs/evidence/3340）。
HANDLERS_SHARDS_DEFAULT="${GATE_HANDLERS_SHARDS_DEFAULT:-2}"
# #3340 D10: 每 worker 内存下限由 R1 实测峰值派生
# （max(300, ceil(SERIAL_PEAK_RSS_MB × 1.25 / 50) × 50)；R1：453MB → 600MB）。
SHARD_MIN_MEM_MB="${GATE_SHARD_MIN_MEM_MB:-600}"
TEST_DIR="${GATE_TEST_DIR:-backend/handlers}"
GO_BIN="${GO_BIN:-go}"
HANDLERS_PKG="tuneloop-backend/handlers"

usage() {
  awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --print) PRINT_ONLY=1; shift ;;
    --selftest) SELFTEST=1; shift ;;
    --static-only) STATIC_ONLY=1; shift ;;
    --stream) STREAM=1; shift ;;
    --log) LOG="${2:-}"; shift 2 ;;
    --scope) SCOPE_REQ="${2:-}"; shift 2 ;;
    --base) BASE_OPT="${2:-}"; shift 2 ;;
    --evidence-out) EVIDENCE_OUT="${2:-}"; shift 2 ;;
    --decision) DECISION_FILE="${2:-}"; shift 2 ;;
    --owner-override) OVERRIDE_FILE="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR:unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# GATE_TIMEOUT must be concrete seconds: the budget report and the retry budgets
# in gate-wave.sh both compare against it, so an unparseable value fails closed
# (also for --print: callers parse the emitted GATE_TIMEOUT).
timeout_seconds() { # <duration> -> seconds on stdout; rc 1 when invalid
  local d="$1" n unit
  case "$d" in
    *s) n="${d%s}"; unit=1 ;;
    *m) n="${d%m}"; unit=60 ;;
    *h) n="${d%h}"; unit=3600 ;;
    *) return 1 ;;
  esac
  case "$n" in ''|*[!0-9]*) return 1 ;; esac
  [ "$n" -ge 1 ] || return 1
  printf '%s\n' $((n * unit))
}

is_uint() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

LIMIT_SEC="$(timeout_seconds "$TIMEOUT")" || {
  echo "ERROR:GATE_TIMEOUT_INVALID GATE_TIMEOUT=${TIMEOUT}" >&2
  exit 2
}
case "$PARALLEL" in
  ''|*[!0-9]*) echo "ERROR:GATE_PARALLEL_NOT_INT GATE_GO_PARALLEL=${PARALLEL}" >&2; exit 2 ;;
esac
[ "$PARALLEL" -ge 1 ] || { echo "ERROR:GATE_PARALLEL_OUT_OF_RANGE GATE_GO_PARALLEL=${PARALLEL}" >&2; exit 2; }
case "$TIGHT_PCT" in
  ''|*[!0-9]*) echo "ERROR:GATE_BUDGET_TIGHT_PCT_INVALID GATE_BUDGET_TIGHT_PCT=${TIGHT_PCT}" >&2; exit 2 ;;
esac
[ "$TIGHT_PCT" -le 100 ] || { echo "ERROR:GATE_BUDGET_TIGHT_PCT_INVALID GATE_BUDGET_TIGHT_PCT=${TIGHT_PCT}" >&2; exit 2; }
[ -n "$TIMEOUT" ] || { echo "ERROR:GATE_TIMEOUT_EMPTY" >&2; exit 2; }

# #3357: scope 参数必须显式合法（fail-closed，不降级成 any）。
case "$SCOPE_REQ" in
  all|changed) ;;
  *) echo "ERROR:GATE_SCOPE_INVALID GATE_SCOPE=${SCOPE_REQ}" >&2; exit 2 ;;
esac
is_uint "$L1_MAX_PKGS" && [ "$L1_MAX_PKGS" -ge 1 ] || {
  echo "ERROR:GATE_L1_MAX_PACKAGES_INVALID GATE_L1_MAX_PACKAGES=${L1_MAX_PKGS}" >&2
  exit 2
}
is_uint "$LOCK_TIMEOUT" && [ "$LOCK_TIMEOUT" -ge 1 ] || {
  echo "ERROR:GATE_L3_LOCK_TIMEOUT_INVALID GATE_L3_LOCK_TIMEOUT=${LOCK_TIMEOUT}" >&2
  exit 2
}
# #3473: static guard stage switch is validated before --print/--selftest too.
case "$GATE_STATIC_GUARDS" in
  0|1) ;;
  *) echo "ERROR:GATE_STATIC_GUARDS_INVALID GATE_STATIC_GUARDS=${GATE_STATIC_GUARDS}" >&2; exit 2 ;;
esac

# --- #3340 shard capacity -----------------------------------------------------
is_uint "$SHARD_MIN_MEM_MB" && [ "$SHARD_MIN_MEM_MB" -ge 1 ] || {
  echo "ERROR:GATE_SHARD_MIN_MEM_INVALID GATE_SHARD_MIN_MEM_MB=${SHARD_MIN_MEM_MB}" >&2
  exit 2
}
is_uint "$HANDLERS_SHARDS_DEFAULT" && [ "$HANDLERS_SHARDS_DEFAULT" -ge 1 ] || {
  echo "ERROR:HANDLERS_SHARDS_DEFAULT_INVALID GATE_HANDLERS_SHARDS_DEFAULT=${HANDLERS_SHARDS_DEFAULT}" >&2
  exit 2
}

SHARDS_REQUESTED="${GATE_HANDLERS_SHARDS:-$HANDLERS_SHARDS_DEFAULT}"
is_uint "$SHARDS_REQUESTED" && [ "$SHARDS_REQUESTED" -ge 1 ] || {
  echo "ERROR:HANDLERS_SHARDS_INVALID GATE_HANDLERS_SHARDS=${GATE_HANDLERS_SHARDS:-}" >&2
  exit 2
}

detect_nproc() {
  if is_uint "${GATE_NPROC:-}" && [ "${GATE_NPROC:-0}" -ge 1 ]; then
    printf '%s\n' "$GATE_NPROC"
    return 0
  fi
  local n
  n="$( (command -v nproc >/dev/null 2>&1 && nproc) || echo 1 )"
  is_uint "$n" && [ "$n" -ge 1 ] || n=1
  printf '%s\n' "$n"
}

detect_mem_available_mb() {
  if is_uint "${GATE_MEM_AVAILABLE_MB:-}"; then
    printf '%s\n' "$GATE_MEM_AVAILABLE_MB"
    return 0
  fi
  local kb=""
  if [ -r /proc/meminfo ]; then
    kb="$(awk '/^MemAvailable:/ { print $2; exit }' /proc/meminfo 2>/dev/null || true)"
  fi
  is_uint "$kb" || kb=0
  printf '%s\n' $(( kb / 1024 ))
}

# resolve_shards REQUESTED NPROC MEM_MB MIN_MB -> "<effective> <mem_cap>"
resolve_shards() {
  local requested="$1" nproc="$2" mem_mb="$3" min_mb="$4" cap eff
  cap=$(( mem_mb / min_mb ))
  [ "$cap" -ge 1 ] || cap=1
  eff="$requested"
  [ "$nproc" -lt "$eff" ] && eff="$nproc"
  [ "$cap" -lt "$eff" ] && eff="$cap"
  [ "$eff" -ge 1 ] || eff=1
  printf '%s %s\n' "$eff" "$cap"
}

NPROC_EFF="$(detect_nproc)"
MEM_AVAILABLE_MB="$(detect_mem_available_mb)"
read -r SHARDS_EFF MEM_CAP <<<"$(resolve_shards "$SHARDS_REQUESTED" "$NPROC_EFF" "$MEM_AVAILABLE_MB" "$SHARD_MIN_MEM_MB")"

if [ "$SHARDS_EFF" -lt "$SHARDS_REQUESTED" ]; then
  echo "WARN:HANDLERS_SHARDS_CLAMPED requested=${SHARDS_REQUESTED} effective=${SHARDS_EFF} mem_available_mb=${MEM_AVAILABLE_MB} nproc=${NPROC_EFF}" >&2
fi

# --- #3340 shard planning ----------------------------------------------------
# 静态扫描顶级用例名（排除 TestMain：其签名不匹配 `(t *testing.T)`），
# LC_ALL=C sort 后按 i % N 分配，确定性可分片。
scan_test_names() {
  local dir="$ROOT/$TEST_DIR" f
  [ -d "$dir" ] || { echo "ERROR:GATE_TEST_DIR_MISSING ${TEST_DIR}" >&2; return 2; }
  local -a files=()
  for f in "$dir"/*_test.go; do
    [ -f "$f" ] && files+=("$f")
  done
  [ "${#files[@]}" -gt 0 ] || { echo "ERROR:GATE_TEST_DIR_EMPTY ${TEST_DIR}" >&2; return 2; }
  grep -hE '^func (Test[A-Za-z0-9_]*)\(t \*testing\.T\)' "${files[@]}" 2>/dev/null \
    | sed -E 's/^func (Test[A-Za-z0-9_]*)\(t \*testing\.T\).*$/\1/' \
    | LC_ALL=C sort || true
}

# plan_shards N < names  ->  "<k>\t<name>" lines
plan_shards() {
  local n="$1" i=0 name
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    printf '%s\t%s\n' $(( i % n )) "$name"
    i=$((i+1))
  done
}

# validate_plan TOTAL N PLANFILE — 校验覆盖率/重复/空分片；失败打印 reason。
validate_plan() {
  local total="$1" n="$2" file="$3" assigned dup k count
  assigned="$(wc -l < "$file" | tr -d ' ')"
  if [ "$assigned" -ne "$total" ]; then
    printf 'coverage assigned=%s total=%s\n' "$assigned" "$total"
    return 1
  fi
  dup="$(cut -f2 "$file" | LC_ALL=C sort | uniq -d | head -1)"
  if [ -n "$dup" ]; then
    printf 'duplicate name=%s\n' "$dup"
    return 1
  fi
  for k in $(seq 0 $(( n - 1 ))); do
    count="$(awk -F'\t' -v k="$k" '$1 == k' "$file" | wc -l | tr -d ' ')"
    if [ "$count" -eq 0 ]; then
      printf 'empty shard=%s\n' "$k"
      return 1
    fi
  done
  return 0
}

shard_regex() { # N K PLANFILE -> regex
  local n="$1" k="$2" file="$3"
  awk -F'\t' -v k="$k" '$1 == k { print $2 }' "$file" \
    | paste -sd'|' - \
    | sed -E 's#^#^(#; s#$#)$#'
}

# failset_of LOGFILE -> 顶级失败用例名（每行一个，LC_ALL=C 排序去重）
#   * 只认行首 `--- FAIL: `：缩进的子测试（`    --- FAIL: TestX/sub`）天然不匹配；
#     额外用 `grep -v /` 兜底，保证子测试永不进入集合。
#   * #3340 D9 的失败判据是「同 commit 串行 vs 分片失败集合差分」，集合解析必须
#     只含顶级用例名，否则子测试会让差分恒非 0。
failset_of() { # <logfile>
  local log="$1"
  [ -r "$log" ] || return 0
  grep -E '^--- FAIL: ' "$log" 2>/dev/null \
    | sed -E 's/^--- FAIL: ([^ ]+).*/\1/' \
    | grep -v '/' \
    | LC_ALL=C sort -u || true
}

# handlers_fail_count LOGFILE -> handlers 顶级失败用例数（与静态用例集求交）
#   非 handlers 包的失败（如 middleware 偶发）不计入。
handlers_fail_count() { # <logfile>
  local log="$1" name n=0
  local -A failed=()
  while IFS= read -r name; do
    [ -n "$name" ] && failed["$name"]=1
  done < <(failset_of "$log")
  for name in "${TEST_NAMES[@]:-}"; do
    [ -n "$name" ] || continue
    if [ -n "${failed[$name]:-}" ]; then n=$((n + 1)); fi
  done
  printf '%s\n' "$n"
}

GO_CMD="go build ./... && go test ./... -count=1 -timeout ${TIMEOUT} -p ${PARALLEL}"
FULL_GATE_CMD="cd backend && ${GO_CMD}"
TEST_DB_TARGET="${TUNELOOP_TEST_DB:-none}"

emit_prelude() {
  printf 'FULL_GATE_CMD=%s\n' "$FULL_GATE_CMD"
  printf 'GATE_PARALLEL=%s\n' "$PARALLEL"
  printf 'GATE_TIMEOUT=%s\n' "$TIMEOUT"
}

emit_plan() { # <total>
  local total="${1:-0}"
  if [ "$SHARDS_EFF" -gt 1 ]; then
    printf 'GATE_MODE=sharded\n'
  else
    printf 'GATE_MODE=serial\n'
  fi
  printf 'HANDLERS_SHARDS_REQUESTED=%s\n' "$SHARDS_REQUESTED"
  printf 'HANDLERS_SHARDS_DEFAULT=%s\n' "$HANDLERS_SHARDS_DEFAULT"
  printf 'HANDLERS_SHARDS=%s\n' "$SHARDS_EFF"
  printf 'HANDLERS_TEST_TOTAL=%s\n' "$total"
  printf 'GATE_SHARD_MIN_MEM_MB=%s\n' "$SHARD_MIN_MEM_MB"
}

# ============================================================================
# #3357 — scope / TIA / decision / evidence / lock / join
# ============================================================================

SCOPE="$SCOPE_REQ"
LEVEL="L3"
REQUIRED_LEVEL="L3"
BASE="none"
TIA_STATE="none"
ESCALATED=0
ESCALATION_REASON="none"
TOTAL_RUN=0
COMPILE_SMOKE=0
RC=0
GATE_LOCK="none"
GATE_JOIN="none"
JOIN_MODE="leader"
JOIN_PATH=""
LOCK_FD=""
LOCK_FILE=""
PW=""
DEC_SCOPE=""
DEC_CHANGED_HASH=""
FORMAL=0
DECISION_STATUS="none"
COMBINATION="not_verified"
DECISION_ID_SRC="none"
DECISION_ID="null"
DECISION_HASH="null"
DECISION_EXPIRES="null"
DECISION_REQUIRED="none"
OWNER_OVERRIDE_JSON="null"
FINGERPRINT=""
EVIDENCE_ID=""
EVIDENCE_PATH="none"
MAX_RSS_MB=0
RSS_SOURCE="none"
RSS_FILE=""
PG_CONNECTIONS="none"
PACKAGES=()
PACKAGE_DIRS=()
OMITTED=()
# D2 的 TIA 依赖缺口（驱动 tia.status 与 tia.unresolved_dependencies）
TIA_UNRESOLVED=()
# D9 的非 Go 映射缺口（驱动 unresolved_changes 与升级原因）
UNRESOLVED_CHANGES=()
# 观测视图：两者的并集，仅用于 GATE_UNRESOLVED token（不参与判定）
UNRESOLVED=()
# D3 判定顺序第 1 条：执行器/环境错误（被测命令未能启动）
EXECUTOR_ERROR=0
# 实际执行范围的语义（module=全模块 ./...，closure=闭包包列表，none=未执行）
PACKAGE_SCOPE="none"
NON_GO_IMPACTS="[]"
SELECTED_IMPORTS=()

rank() { case "${1:-}" in L0) echo 0 ;; L1) echo 1 ;; L2) echo 2 ;; L3) echo 3 ;; *) echo 99 ;; esac; }
max_level() { if [ "$(rank "$1")" -ge "$(rank "$2")" ]; then printf '%s' "$1"; else printf '%s' "$2"; fi; }

norm_path() {
  local p="${1:-}"
  while :; do
    case "$p" in
      ./*) p="${p#./}" ;;
      *) break ;;
    esac
  done
  printf '%s' "$p"
}

now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }
epoch_of() { date -u -d "$1" +%s 2>/dev/null || date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2>/dev/null || echo 0; }

csv_or_none() { # array name
  local -n _arr="$1"
  if [ "${#_arr[@]}" -eq 0 ]; then printf 'none'; else printf '%s' "$(IFS=,; echo "${_arr[*]}")"; fi
}

# --- D7: decision / owner override 校验（执行前，失败不取锁、不执行、不写证据） --
validate_decision() {
  local f="$DECISION_FILE" h now exp
  if [ ! -r "$f" ] || ! command -v jq >/dev/null 2>&1 || ! jq -e . "$f" >/dev/null 2>&1; then
    echo "ERROR:GATE_DECISION_INVALID file=${f}" >&2
    return 2
  fi
  [ "$(jq -r '.schema_version // ""' "$f")" = "verification-decision-v1" ] || {
    echo "ERROR:GATE_DECISION_SCHEMA_INVALID" >&2; return 2; }
  local d_commit d_req d_scope d_sel d_run d_hash d_chash
  d_commit="$(jq -r '.commit // ""' "$f")"
  d_req="$(jq -r '.required_level // ""' "$f")"
  d_scope="$(jq -r '.scope // ""' "$f")"
  d_sel="$(jq -r '.selector_revision // ""' "$f")"
  d_run="$(jq -r '.runner_revision // ""' "$f")"
  d_hash="$(jq -r '.decision_hash // ""' "$f")"
  d_chash="$(jq -r '.changed_files_hash // ""' "$f")"
  case "$d_req" in L0|L1|L2|L3) ;; *) echo "ERROR:GATE_DECISION_LEVEL_INVALID level=${d_req}" >&2; return 2 ;; esac
  case "$d_scope" in all|changed) ;; *) echo "ERROR:GATE_DECISION_SCOPE_INVALID scope=${d_scope}" >&2; return 2 ;; esac
  # D7：decision 的 scope 必须与本次请求一致。跨档接受会静默跳过 changed_files_hash 校验
  # （该检查只在 changed 路径），因此显式拒绝而不是降级。
  [ "$d_scope" = "$SCOPE" ] || {
    echo "ERROR:GATE_DECISION_SCOPE_MISMATCH decision=${d_scope} requested=${SCOPE}" >&2; return 2; }

  local head sha
  head="$(git -C "$ROOT" rev-parse --verify HEAD 2>/dev/null || echo none)"
  sha="$(git -C "$ROOT" rev-parse --verify "${d_commit}^{commit}" 2>/dev/null || echo none)"
  [ "$sha" != "none" ] && [ "$sha" = "$head" ] || {
    echo "ERROR:GATE_DECISION_COMMIT_MISMATCH decision=${d_commit} head=${head}" >&2; return 2; }

  now="$(date -u +%s)"
  exp="$(epoch_of "$(jq -r '.expires_at // ""' "$f")")"
  [ "$exp" -gt "$now" ] || { echo "ERROR:GATE_DECISION_EXPIRED expires_at=$(jq -r '.expires_at // ""' "$f")" >&2; return 2; }

  [ "$d_sel" = "tia-v1" ] || { echo "ERROR:GATE_DECISION_SELECTOR_MISMATCH selector=${d_sel}" >&2; return 2; }
  local runner_now
  runner_now="$(sha256sum "$0" 2>/dev/null | awk '{print substr($1,1,12)}')"
  [ "$d_run" = "$runner_now" ] || {
    echo "ERROR:GATE_DECISION_RUNNER_MISMATCH runner=${d_run} current=${runner_now}" >&2; return 2; }

  local recomputed
  recomputed="$(jq -S -c 'del(.decision_hash)' "$f" | sha256sum | awk '{print $1}')"
  [ "$recomputed" = "$d_hash" ] || { echo "ERROR:GATE_DECISION_HASH_MISMATCH" >&2; return 2; }

  DECISION_ID_SRC="verify-request"
  DECISION_ID="$(jq -r '.decision_id' "$f")"
  DECISION_HASH="$d_hash"
  DECISION_EXPIRES="$(jq -r '.expires_at' "$f")"
  DECISION_REQUIRED="$d_req"
  DEC_CHANGED_HASH="$d_chash"
  DEC_SCOPE="$d_scope"
  return 0
}

validate_owner_override() {
  local f="$OVERRIDE_FILE"
  if [ ! -r "$f" ] || ! command -v jq >/dev/null 2>&1 || ! jq -e . "$f" >/dev/null 2>&1; then
    echo "ERROR:GATE_OWNER_OVERRIDE_INVALID file=${f}" >&2
    return 2
  fi
  [ "$(jq -r '.schema_version // ""' "$f")" = "owner-override-v1" ] || {
    echo "ERROR:GATE_OWNER_OVERRIDE_SCHEMA_INVALID" >&2; return 2; }
  local o_owner o_reason o_scope o_commit o_ts o_hash o_recomputed
  o_owner="$(jq -r '.owner // ""' "$f")"
  o_reason="$(jq -r '.reason // ""' "$f")"
  o_scope="$(jq -r '.scope // ""' "$f")"
  o_commit="$(jq -r '.commit // ""' "$f")"
  o_ts="$(jq -r '.timestamp // ""' "$f")"
  o_hash="$(jq -r '.override_hash // ""' "$f")"
  [ -n "$o_owner" ] && [ -n "$o_reason" ] && [ -n "$o_ts" ] || {
    echo "ERROR:GATE_OWNER_OVERRIDE_INCOMPLETE" >&2; return 2; }
  case "$o_scope" in all|changed) ;; *) echo "ERROR:GATE_OWNER_OVERRIDE_SCOPE_INVALID scope=${o_scope}" >&2; return 2 ;; esac
  local head
  head="$(git -C "$ROOT" rev-parse --verify HEAD 2>/dev/null || echo none)"
  [ "$o_commit" = "$head" ] || {
    echo "ERROR:GATE_OWNER_OVERRIDE_COMMIT_MISMATCH override=${o_commit} head=${head}" >&2; return 2; }
  o_recomputed="$(jq -S -c 'del(.override_hash)' "$f" | sha256sum | awk '{print $1}')"
  [ "$o_recomputed" = "$o_hash" ] || { echo "ERROR:GATE_OWNER_OVERRIDE_HASH_MISMATCH" >&2; return 2; }
  OWNER_OVERRIDE_JSON="$(jq -S -c 'del(.override_hash) + {override_hash: .override_hash}' "$f")"
  DECISION_ID_SRC="owner-override"
  DECISION_ID="$(jq -r '.override_id // .override_hash' "$f")"
  DECISION_HASH="$o_hash"
  DECISION_REQUIRED="$o_scope"
  case "$o_scope" in
    all) DECISION_REQUIRED="L3" ;;
    changed) DECISION_REQUIRED="L1" ;;
  esac
  return 0
}

# --- 改动集 -----------------------------------------------------------------
collect_changed_paths() { # <outfile>
  local out="$1" log_rel=""
  : >"$out"
  git -C "$ROOT" diff --name-only "$BASE" -- . >>"$out" 2>/dev/null || true
  git -C "$ROOT" ls-files -o --exclude-standard >>"$out" 2>/dev/null || true
  # 本脚本自己的产物不得算成改动：默认日志（tmp/gate-*.log）、分片工作目录
  # （tmp/gate-shards-*）、自测目录（tmp/selftest-*），以及本次 --log（可能任意位置）。
  case "${LOG:-}" in
    "$ROOT"/*) log_rel="${LOG#"$ROOT"/}" ;;
  esac
  awk -v logrel="$log_rel" '
    logrel != "" && $0 == logrel { next }
    /^tmp\/(gate-[0-9]|gate-shards-|selftest-)/ { next }
    { print }
  ' "$out" >"$out.clean" 2>/dev/null || true
  mv "$out.clean" "$out"
  LC_ALL=C sort -u "$out" -o "$out"
  grep -v '^[[:space:]]*$' "$out" >"$out.clean" 2>/dev/null || true
  mv "$out.clean" "$out"
}

# --- TIA 规划（changed 档） --------------------------------------------------
plan_changed_scope() {
  local work="$1"
  if [ -n "$BASE_OPT" ]; then
    BASE="$(git -C "$ROOT" rev-parse --verify "${BASE_OPT}^{commit}" 2>/dev/null)" \
      || { echo "ERROR:GATE_SCOPE_BASE_INVALID base=${BASE_OPT}" >&2; return 2; }
  else
    BASE="$(git -C "$ROOT" merge-base HEAD origin/main 2>/dev/null)" \
      || { echo "ERROR:GATE_SCOPE_BASE_INVALID default_base=origin/main" >&2; return 2; }
  fi

  collect_changed_paths "$work/changed.txt"

  # 包表：Dir|ImportPath|Deps（一次调用，TIA 与闭包共用）
  local raw="$work/pkgs.raw"
  ( cd "$ROOT/backend" && "$GO_BIN" list -f '{{.Dir}}|{{.ImportPath}}|{{join .Deps " "}}' ./... ) \
    >"$raw" 2>"$work/list.err"
  if [ $? -ne 0 ]; then
    cat "$work/list.err" >&2 2>/dev/null || true
    echo "ERROR:GATE_SCOPE_LIST_FAILED" >&2
    return 2
  fi

  declare -gA PKG_DEPS=()
  declare -gA DIR_TO_PKG=()
  local line dir imp deps n=0
  while IFS='|' read -r dir imp deps; do
    [ -n "${imp:-}" ] || continue
    PKG_DEPS["$imp"]="${deps:-}"
    DIR_TO_PKG["$dir"]="$imp"
    n=$((n + 1))
  done <"$raw"
  if [ "$n" -eq 0 ]; then
    echo "ERROR:GATE_SCOPE_LIST_EMPTY" >&2
    return 2
  fi

  declare -gA CHANGED_PKG=()
  declare -gA SELECTED=()
  local path abs pkg cat act
  local root_pkg_changed=0
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    path="$(norm_path "$path")"
    case "$path" in
      backend/*.go)
        abs="$ROOT/${path%/*}"
        pkg="${DIR_TO_PKG[$abs]:-}"
        if [ -z "$pkg" ]; then
          # D2：无法归属到任何 go list 包的 Go 文件 = TIA 依赖缺口
          TIA_STATE="incomplete"
          TIA_UNRESOLVED+=("$path")
          UNRESOLVED+=("$path")
        else
          CHANGED_PKG["$pkg"]=1
        fi
        ;;
      backend/go.mod|backend/go.sum)
        # D2：模块依赖表改动 = TIA 依赖缺口
        TIA_STATE="incomplete"
        TIA_UNRESOLVED+=("$path")
        UNRESOLVED+=("$path")
        ;;
      backend/*)
        # D2：backend 下非 Go 文件 = TIA 依赖缺口（不得当作 conservative）
        TIA_STATE="incomplete"
        TIA_UNRESOLVED+=("$path")
        UNRESOLVED+=("$path")
        ;;
      *)
        read -r cat act <<<"$(bash "$SCRIPT_DIR/gate-impact-map.sh" --path "$path" | tr '\t' ' ')"
        case "${cat:-unresolved}" in
          go_package)
            abs="$ROOT/${path%/*}"
            pkg="${DIR_TO_PKG[$abs]:-}"
            if [ -z "$pkg" ]; then
              # D2：包目录之外的 Go 文件（无法归属）= TIA 依赖缺口
              TIA_STATE="incomplete"
              TIA_UNRESOLVED+=("$path")
              UNRESOLVED+=("$path")
            else
              CHANGED_PKG["$pkg"]=1
            fi ;;
          docs_only) : ;;
          high_risk) [ "$ESCALATED" = "1" ] || { ESCALATED=1; ESCALATION_REASON="high_risk"; } ;;
          unresolved)
            # D9：非 Go 映射缺口。它是「本次执行无法证明覆盖」的缺口，
            # 不是 TIA 依赖模型缺口——不得写进 tia.unresolved_dependencies。
            UNRESOLVED_CHANGES+=("$path")
            UNRESOLVED+=("$path")
            [ "$ESCALATED" = "1" ] || { ESCALATED=1; ESCALATION_REASON="unresolved"; } ;;
          *) [ "$ESCALATED" = "1" ] || { ESCALATED=1; ESCALATION_REASON="non_go_impact"; } ;;
        esac
        ;;
    esac
  done <"$work/changed.txt"

  # 根包（模块根 package main）改动 → conservative（它无人 import，但接线波及
  # 所有被它 import 的包）。
  local root_dir root_imp=""
  root_dir="$(cd "$ROOT/backend" && pwd -P)"
  root_imp="${DIR_TO_PKG[$root_dir]:-}"
  for pkg in "${!CHANGED_PKG[@]}"; do
    [ "$pkg" = "$root_imp" ] && [ -n "$root_imp" ] && root_pkg_changed=1
  done

  # 反向依赖闭包：反向遍历 Deps（传递闭包，Deps 已是传递闭包）
  for pkg in "${!CHANGED_PKG[@]}"; do SELECTED["$pkg"]=1; done
  local changed_any=0
  for pkg in "${!CHANGED_PKG[@]}"; do changed_any=1; done
  if [ "$changed_any" = "1" ]; then
    local p d dep done=0
    for d in $(seq 1 "$n"); do
      done=1
      for p in "${!PKG_DEPS[@]}"; do
        [ -n "${SELECTED[$p]:-}" ] && continue
        for dep in ${PKG_DEPS[$p]}; do
          if [ -n "${SELECTED[$dep]:-}" ]; then SELECTED["$p"]=1; done=0; break; fi
        done
      done
      [ "$done" = "1" ] && break
    done
    # 二进制入口（模块根包）是集成接线点：只要有任何非根包改动就把它纳入范围
    if [ -n "$root_imp" ] && [ "${SELECTED[$root_imp]:-}" != "1" ]; then
      SELECTED["$root_imp"]=1
    fi
    if [ "$root_pkg_changed" = "1" ]; then
      for dep in ${PKG_DEPS[$root_imp]:-}; do SELECTED["$dep"]=1; done
    fi
  fi

  if [ "$TIA_STATE" != "incomplete" ]; then
    if [ "$root_pkg_changed" = "1" ]; then
      TIA_STATE="conservative"
    elif [ "$changed_any" = "1" ]; then
      TIA_STATE="complete"
    else
      # 无 Go 改动：覆盖范围精确（0 个包），状态仍是 complete（不是 incomplete）
      TIA_STATE="complete"
    fi
  fi

  local -a sel=()
  for pkg in "${!SELECTED[@]}"; do sel+=("$pkg"); done
  if [ "${#sel[@]}" -gt 0 ]; then
    while IFS= read -r pkg; do SELECTED_IMPORTS+=("$pkg"); done < <(printf '%s\n' "${sel[@]}" | LC_ALL=C sort)
  fi
  PACKAGES=(${SELECTED_IMPORTS[@]+"${SELECTED_IMPORTS[@]}"})
  for pkg in ${SELECTED_IMPORTS[@]+"${SELECTED_IMPORTS[@]}"}; do
    for dir in "${!DIR_TO_PKG[@]}"; do
      if [ "${DIR_TO_PKG[$dir]}" = "$pkg" ]; then PACKAGE_DIRS+=("${dir#"$ROOT"/}"); fi
    done
  done

  # 预算：超限升级 L3，**不删包**
  if [ "${#PACKAGES[@]}" -gt "$L1_MAX_PKGS" ]; then
    ESCALATED=1
    [ "$ESCALATION_REASON" = "none" ] && ESCALATION_REASON="budget_exceeded"
  fi

  if [ "${#PACKAGES[@]}" -eq 0 ] && [ "$ESCALATED" = "0" ] && [ "$TIA_STATE" != "incomplete" ]; then
    LEVEL="L0"
    PACKAGE_SCOPE="none"
  elif [ "$ESCALATED" = "1" ] || [ "$TIA_STATE" = "incomplete" ]; then
    LEVEL="L3"
    PACKAGE_SCOPE="module"
    if [ "$TIA_STATE" = "incomplete" ]; then
      ESCALATED=1
      [ "$ESCALATION_REASON" = "none" ] && ESCALATION_REASON="tia_incomplete"
    fi
  else
    LEVEL="L1"
    PACKAGE_SCOPE="closure"
  fi

  if [ "$ESCALATED" = "1" ]; then
    # 升级执行仍标 INSUFFICIENT：决策要求的层级没有被原样满足
    :
  fi
  return 0
}

compute_config_hash() {
  printf 'scope=%s\nlevel=%s\ntimeout=%s\nparallel=%s\nshards=%s\ntight_pct=%s\nl1_max_packages=%s\nselector_revision=tia-v1\n' \
    "$SCOPE" "$LEVEL" "$TIMEOUT" "$PARALLEL" "$SHARDS_EFF" "$TIGHT_PCT" "$L1_MAX_PKGS" \
    | LC_ALL=C sort | sha256sum | awk '{print $1}'
}

# fingerprint 必须包含 commit：否则不同 commit 的同样 scope/config 会被当成同一个
# 执行任务（Join/复用跨 commit 证据是错误的）。这是对 D8「相同 fingerprint」的收紧，
# 见 docs/ops/gate-design-review.md §5。
compute_fingerprint() {
  local cfg="$1" pkgs decision_hash
  pkgs="$(printf '%s\n' ${PACKAGES[@]+"${PACKAGES[@]}"} | LC_ALL=C sort | paste -sd, -)"
  decision_hash="$(printf '%s' "$DECISION_HASH")"
  printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$SCOPE" "$BASE" "${COMMIT_SHA:-none}" "$pkgs" "tia-v1" \
    "$(sha256sum "$0" 2>/dev/null | awk '{print substr($1,1,12)}')" "$cfg" "$decision_hash" \
    | sha256sum | awk '{print $1}'
}

# --- 锁（D4） ---------------------------------------------------------------
lock_dir() {
  if [ -n "$LOCK_DIR_ENV" ]; then printf '%s\n' "$LOCK_DIR_ENV"; return 0; fi
  local base="${OPENCODE_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/opencode}"
  printf '%s/locks\n' "$base"
}

repo_key() {
  local common url
  common="$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || echo none)"
  url="$(git -C "$ROOT" config --get remote.origin.url 2>/dev/null || echo none)"
  printf '%s|%s\n' "$common" "$url" | sha256sum | awk '{print substr($1,1,12)}'
}

acquire_lock() { # <lockfile>
  local lf="$1"
  if ! command -v flock >/dev/null 2>&1; then
    echo "WARN:GATE_LOCK_UNAVAILABLE" >&2
    GATE_LOCK="none"
    return 0
  fi
  local dir
  dir="$(dirname "$lf")"
  if ! mkdir -p "$dir" 2>/dev/null; then
    echo "WARN:GATE_LOCK_DIR_FALLBACK dir=$dir" >&2
    dir="$ROOT/tmp/gate-locks"
    mkdir -p "$dir" 2>/dev/null || { echo "ERROR:GATE_LOCK_DIR_UNWRITABLE" >&2; return 2; }
    lf="$dir/$(basename "$lf")"
  fi
  # 用追加打开：`>` 会在等待者取锁**之前**就把 leader 写入的元数据截断，
  # 使运行期 owner_pid/scope 观测静默失效。截断只在拿到锁之后做。
  exec {LOCK_FD}>>"$lf" || { echo "ERROR:GATE_LOCK_OPEN_FAILED file=$lf" >&2; return 2; }
  if ! flock -w "$LOCK_TIMEOUT" "$LOCK_FD"; then
    echo "ERROR:GATE_L3_LOCK_TIMEOUT file=$lf timeout=${LOCK_TIMEOUT}" >&2
    return 75
  fi
  : >"$lf"
  {
    printf 'owner_pid=%s\n' "$$"
    printf 'scope=%s\n' "$SCOPE"
    printf 'commit=%s\n' "$(git -C "$ROOT" rev-parse --verify HEAD 2>/dev/null || echo none)"
    printf 'started_at=%s\n' "$(now_iso)"
  } >"$lf"
  GATE_LOCK="flock"
  LOCK_FILE="$lf"
  return 0
}

release_lock() {
  if [ -n "${LOCK_FD:-}" ] && [ "${GATE_LOCK:-none}" = "flock" ]; then
    flock -u "$LOCK_FD" 2>/dev/null || true
    # 用 eval 关闭 fd：`exec {var}>&- 2>/dev/null` 会让 2>/dev/null 变成永久重定向
    # （exec 无命令时重定向对当前 shell 生效），后续 WARN 会整段丢失。
    eval "exec ${LOCK_FD}>&-" 2>/dev/null || true
    LOCK_FD=""
  fi
}

# --- Join（D8；需要 --evidence-out） ---------------------------------------
join_file_path() { printf '%s/join/%s.json\n' "$(lock_dir)" "$1"; }

join_probe() { # <joinfile> <evidence-out> ; sets GATE_JOIN / JOIN_MODE
  local jf="$1" out="$2"
  JOIN_MODE="leader"
  GATE_JOIN="none"
  [ -f "$jf" ] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  local st pid lease now ev rc
  st="$(jq -r '.state // "none"' "$jf" 2>/dev/null)"
  pid="$(jq -r '.leader_pid // 0' "$jf" 2>/dev/null)"
  lease="$(jq -r '.lease_until_epoch // 0' "$jf" 2>/dev/null)"
  now="$(date -u +%s)"
  case "$st" in
    running)
      if is_uint "$pid" && [ "$pid" -gt 0 ] && kill -0 "$pid" 2>/dev/null && [ "$lease" -ge "$now" ]; then
        JOIN_MODE="join"; GATE_JOIN="joined"
      else
        JOIN_MODE="takeover"; GATE_JOIN="takeover"
      fi ;;
    completed|failed)
      ev="$(jq -r '.evidence_path // ""' "$jf" 2>/dev/null)"
      if [ -n "$ev" ] && [ -r "$ev" ]; then
        JOIN_MODE="reuse"; GATE_JOIN="reused"
      else
        JOIN_MODE="leader"
      fi ;;
    *) JOIN_MODE="leader" ;;
  esac
}

write_join_state() { # <joinfile> <state> <pid> <rc> <evidence> <attempt>
  local jf="$1" st="$2" pid="$3" rc="$4" ev="$5" attempt="$6" now lease
  now="$(date -u +%s)"
  lease=$((now + LOCK_TIMEOUT))
  mkdir -p "$(dirname "$jf")" 2>/dev/null || true
  jq -n --arg fingerprint "$FINGERPRINT" --arg state "$st" \
    --argjson pid "$pid" --argjson rc "$rc" --arg evidence "$ev" \
    --argjson attempt "$attempt" --argjson lease "$lease" \
    --arg updated_at "$(now_iso)" \
    '{fingerprint:$fingerprint, state:$state, leader_pid:$pid, rc:$rc,
      evidence_path:$evidence, attempt:$attempt, lease_until_epoch:$lease,
      updated_at:$updated_at}' >"$jf.tmp.$$" 2>/dev/null \
    && mv "$jf.tmp.$$" "$jf" 2>/dev/null || true
}

join_wait() { # <joinfile> <timeout-sec> -> prints rc of leader
  local jf="$1" limit="$2" i=0 st
  while [ "$i" -lt "$limit" ]; do
    st="$(jq -r '.state // "running"' "$jf" 2>/dev/null)"
    case "$st" in
      completed|failed) jq -r '.rc // 0' "$jf" 2>/dev/null; return 0 ;;
    esac
    sleep 1
    i=$((i + 1))
  done
  echo 75
}

# --- 观测 -------------------------------------------------------------------
probe_time_bin() {
  if [ -n "$TIME_BIN" ] && [ -x "$TIME_BIN" ] \
     && "$TIME_BIN" -f '%M' -o /dev/null true >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

observe_rss_from() { # <rssfile>
  local f="$1" kb
  if [ -r "$f" ]; then
    kb="$(awk 'END {print $1}' "$f" 2>/dev/null)"
    if is_uint "$kb" && [ "$kb" -gt 0 ]; then
      MAX_RSS_MB=$(( kb / 1024 ))
      [ "$MAX_RSS_MB" -ge 1 ] || MAX_RSS_MB=1
      RSS_SOURCE="gnu-time"
      return 0
    fi
  fi
  MAX_RSS_MB=0
  RSS_SOURCE="none"
}

host_load1() {
  local v=""
  if [ -r /proc/loadavg ]; then
    v="$(awk '{print int($1)}' /proc/loadavg 2>/dev/null)"
  fi
  is_uint "$v" || v="none"
  printf '%s\n' "$v"
}

pg_connections() {
  if [ -z "$PG_CONN_CMD" ]; then printf 'none\n'; return 0; fi
  local out v
  out="$(bash -c "$PG_CONN_CMD" 2>/dev/null | head -1)"
  v="$(printf '%s' "$out" | tr -dc '0-9')"
  if is_uint "$v" && [ -n "$v" ]; then printf '%s\n' "$v"; else printf 'none\n'; fi
}

# --- 执行：all / 升级 L3（既有路径，行为逐字保留） ---------------------------
run_all_scope() { # -> sets RC + stats globals
  local names total
  names="$(scan_test_names)" || return 2
  TEST_NAMES=()
  while IFS= read -r _n; do [ -n "$_n" ] && TEST_NAMES+=("$_n"); done <<<"$names"
  total="${#TEST_NAMES[@]}"
  TOTAL_RUN="$total"
  COMPILE_SMOKE=1

  if [ "$SHARDS_EFF" -le 1 ]; then
    unset TUNELOOP_TEST_WORKER
    local wrap=()
    if [ "$RSS_SOURCE" = "probe-ok" ]; then
      wrap=("$TIME_BIN" -f '%M' -o "$RSS_FILE")
    fi
    if [ "$STREAM" = "1" ]; then
      ( cd "$ROOT/backend" && ${wrap[@]+"${wrap[@]}"} bash -c "$GO_CMD" ) 2>&1 | tee "$LOG"
      RC="${PIPESTATUS[0]}"
    else
      ( cd "$ROOT/backend" && ${wrap[@]+"${wrap[@]}"} bash -c "$GO_CMD" ) >"$LOG" 2>&1
      RC=$?
    fi
    if [ "${#wrap[@]}" -gt 0 ]; then observe_rss_from "$RSS_FILE"; else RSS_SOURCE="none"; MAX_RSS_MB=0; fi
    SHARDED_DB_DISTINCT=-; SHARD_OVERLAP=-; SHARD_COVERAGE_OK=-; SHARD_DUP=-
    SHARD_CLONE_ERROR=0
    SQLSTATE_57P01_COUNT="$(grep -c '57P01' "$LOG" 2>/dev/null || true)"
    is_uint "$SQLSTATE_57P01_COUNT" || SQLSTATE_57P01_COUNT=0
    HANDLERS_FAIL="$(handlers_fail_count "$LOG")"
    is_uint "$HANDLERS_FAIL" || HANDLERS_FAIL=0
    HANDLERS_TESTS_RUN=-; TESTS_RUN_EQ_TOTAL=-; HANDLERS_WALL_SEC=-
  else
    local WORKK
    WORKK="$(mktemp -d "$ROOT/tmp/gate-shards-XXXXXX")" || return 2
    local plan_file="$WORKK/plan.tsv"
    printf '%s\n' "$names" | plan_shards "$SHARDS_EFF" > "$plan_file"
    if ! plan_reason="$(validate_plan "$total" "$SHARDS_EFF" "$plan_file" 2>&1)"; then
      echo "ERROR:HANDLERS_SHARD_PLAN_INVALID total=${total} shards=${SHARDS_EFF} reason=${plan_reason}" >&2
      emit_plan "$total"
      printf 'SHARD_COVERAGE_OK=0\nSHARD_DUP=1\n'
      printf 'FULL_SUITE_EXIT=2\nRESULT: FAIL\n'
      rm -rf "$WORKK"
      return 2
    fi
    SHARD_COVERAGE_OK=1
    SHARD_DUP=0

    ( cd "$ROOT/backend" && "$GO_BIN" build ./... ) >"$WORKK/build.log" 2>&1
    local BUILD_RC=$?
    if [ "$BUILD_RC" != "0" ]; then
      cp "$WORKK/build.log" "$LOG"
      [ "$STREAM" = "1" ] && cat "$LOG"
      echo "ERROR:HANDLERS_SHARD_BUILD_FAILED rc=${BUILD_RC}" >&2
      emit_plan "$total"
      printf 'FULL_SUITE_EXIT=%s\n' "$BUILD_RC"
      printf 'RESULT: FAIL\n'
      rm -rf "$WORKK"
      return "$BUILD_RC"
    fi

    local -a pids=()
    local k=0 regex
    while [ "$k" -lt "$SHARDS_EFF" ]; do
      regex="$(shard_regex "$SHARDS_EFF" "$k" "$plan_file")"
      (
        date +%s%N > "$WORKK/shard-$k.start"
        cd "$ROOT/backend" || exit 2
        TUNELOOP_TEST_WORKER="$k" "$GO_BIN" test ./handlers \
          -count=1 -timeout "$TIMEOUT" -v -run "$regex"
        rc=$?
        date +%s%N > "$WORKK/shard-$k.end"
        echo "$rc" > "$WORKK/shard-$k.rc"
        exit "$rc"
      ) >"$WORKK/shard-$k.log" 2>&1 &
      pids+=($!)
      k=$((k + 1))
    done

    local HANDLERS_RC=0 pid
    for pid in "${pids[@]}"; do
      if ! wait "$pid"; then
        HANDLERS_RC=1
      fi
    done

    ( cd "$ROOT/backend" && "$GO_BIN" list ./... ) >"$WORKK/pkglist.log" 2>&1
    local LIST_RC=$? REST_RC REST_PKGS=()
    if [ "$LIST_RC" != "0" ]; then
      REST_RC="$LIST_RC"
      cp "$WORKK/pkglist.log" "$WORKK/rest.log"
    else
      mapfile -t REST_PKGS < <(grep -v -x "$HANDLERS_PKG" "$WORKK/pkglist.log")
      if [ "${#REST_PKGS[@]}" -eq 0 ]; then
        : > "$WORKK/rest.log"
        REST_RC=0
      else
        ( cd "$ROOT/backend" && "$GO_BIN" test "${REST_PKGS[@]}" \
            -count=1 -timeout "$TIMEOUT" -p "$PARALLEL" ) >"$WORKK/rest.log" 2>&1
        REST_RC=$?
      fi
    fi

    RC=0
    [ "$HANDLERS_RC" = "0" ] || RC=1
    [ "$REST_RC" = "0" ] || RC=1

    : > "$LOG"
    k=0
    while [ "$k" -lt "$SHARDS_EFF" ]; do
      cat "$WORKK/shard-$k.log" >> "$LOG" 2>/dev/null || true
      k=$((k + 1))
    done
    cat "$WORKK/rest.log" >> "$LOG" 2>/dev/null || true
    if [ "$STREAM" = "1" ]; then
      cat "$LOG"
    fi

    HANDLERS_TESTS_RUN="$(grep -E '^=== RUN   [^/[:space:]]+$' "$LOG" 2>/dev/null \
      | sed -E 's/^=== RUN   //' | LC_ALL=C sort -u | wc -l | tr -d ' ' || true)"
    is_uint "$HANDLERS_TESTS_RUN" || HANDLERS_TESTS_RUN=0
    if [ "$HANDLERS_TESTS_RUN" = "$total" ] && [ "$total" -gt 0 ]; then
      TESTS_RUN_EQ_TOTAL=1
    else
      TESTS_RUN_EQ_TOTAL=0
      RC=1
    fi

    SHARDED_DB_DISTINCT="$(grep -E '^TEST_DB_NAME=' "$LOG" 2>/dev/null \
      | sed -E 's/^TEST_DB_NAME=//' | LC_ALL=C sort -u | wc -l | tr -d ' ' || true)"
    is_uint "$SHARDED_DB_DISTINCT" || SHARDED_DB_DISTINCT=0
    [ "$SHARDED_DB_DISTINCT" -ge "$SHARDS_EFF" ] || RC=1

    SHARD_CLONE_ERROR="$(grep -cE 'FATAL: (prepare run database|clone test db|ensure template)|is being accessed by other users' "$LOG" 2>/dev/null || true)"
    is_uint "$SHARD_CLONE_ERROR" || SHARD_CLONE_ERROR=0
    [ "$SHARD_CLONE_ERROR" = "0" ] || RC=1

    SQLSTATE_57P01_COUNT="$(grep -c '57P01' "$LOG" 2>/dev/null || true)"
    is_uint "$SQLSTATE_57P01_COUNT" || SQLSTATE_57P01_COUNT=0

    HANDLERS_FAIL="$(handlers_fail_count "$LOG")"
    is_uint "$HANDLERS_FAIL" || HANDLERS_FAIL=0
    [ "$HANDLERS_FAIL" = "0" ] || RC=1

    SHARD_OVERLAP=0
    if [ "$SHARDS_EFF" -gt 1 ]; then
      local max_start=0 min_end=0 seen_end=0 s e d
      k=0
      while [ "$k" -lt "$SHARDS_EFF" ]; do
        s="$(cat "$WORKK/shard-$k.start" 2>/dev/null || echo 0)"
        e="$(cat "$WORKK/shard-$k.end" 2>/dev/null || echo 0)"
        is_uint "$s" || s=0
        is_uint "$e" || e=0
        [ "$s" -gt "$max_start" ] && max_start="$s"
        if [ "$e" -gt 0 ] && { [ "$seen_end" = "0" ] || [ "$e" -lt "$min_end" ]; }; then
          min_end="$e"
          seen_end=1
        fi
        k=$((k + 1))
      done
      if [ "$max_start" -gt 0 ] && [ "$seen_end" = "1" ] && [ "$min_end" -gt "$max_start" ]; then
        SHARD_OVERLAP=1
      fi
      [ "$SHARD_OVERLAP" = "1" ] || RC=1
    fi

    HANDLERS_WALL_SEC=0
    k=0
    while [ "$k" -lt "$SHARDS_EFF" ]; do
      local s e d
      s="$(cat "$WORKK/shard-$k.start" 2>/dev/null || echo 0)"
      e="$(cat "$WORKK/shard-$k.end" 2>/dev/null || echo 0)"
      is_uint "$s" || s=0
      is_uint "$e" || e=0
      d=$(( (e - s) / 1000000000 ))
      [ "$d" -gt "$HANDLERS_WALL_SEC" ] && HANDLERS_WALL_SEC="$d"
      k=$((k + 1))
    done
    RSS_SOURCE="none"; MAX_RSS_MB=0
    rm -rf "$WORKK"
  fi
  return 0
}

# --- 执行：L1（changed 档） --------------------------------------------------
run_l1_scope() {
  local pkgs=(${SELECTED_IMPORTS[@]+"${SELECTED_IMPORTS[@]}"})
  if [ "${#pkgs[@]}" -eq 0 ]; then
    COMPILE_SMOKE=0
    RC=0
    return 0
  fi
  : >"$LOG"
  local wrap=()
  if [ "$RSS_SOURCE" = "probe-ok" ]; then wrap=("$TIME_BIN" -f '%M' -o "$RSS_FILE"); fi

  ( cd "$ROOT/backend" && ${wrap[@]+"${wrap[@]}"} "$GO_BIN" build ./... ) >>"$LOG" 2>&1
  local build_rc=$?
  if [ "$build_rc" = "127" ]; then
    # 构建进程创建失败（执行器不可用）= 执行器错误，不是测试失败（D3 第 1 条）
    EXECUTOR_ERROR=1
    echo "ERROR:GATE_EXECUTOR_SPAWN_FAILED rc=127" >&2
  fi
  local test_rc=1 smoke_rc=1
  if [ "$build_rc" = "0" ]; then
    ( cd "$ROOT/backend" && "$GO_BIN" test "${pkgs[@]}" \
        -count=1 -timeout "$TIMEOUT" -p "$PARALLEL" ) >>"$LOG" 2>&1
    test_rc=$?
    ( cd "$ROOT/backend" && "$GO_BIN" test ./... -run '^$' -count=1 ) >>"$LOG" 2>&1
    smoke_rc=$?
  fi
  COMPILE_SMOKE=0
  [ "$smoke_rc" = "0" ] && COMPILE_SMOKE=1
  [ "$STREAM" = "1" ] && cat "$LOG"
  RC=0
  [ "$build_rc" = "0" ] || RC=1
  [ "$test_rc" = "0" ] || RC=1
  [ "$smoke_rc" = "0" ] || RC=1
  if [ "${#wrap[@]}" -gt 0 ]; then observe_rss_from "$RSS_FILE"; else RSS_SOURCE="none"; MAX_RSS_MB=0; fi
  SQLSTATE_57P01_COUNT="$(grep -c '57P01' "$LOG" 2>/dev/null || true)"
  is_uint "$SQLSTATE_57P01_COUNT" || SQLSTATE_57P01_COUNT=0
  HANDLERS_FAIL=0
  return 0
}

# 实际执行的命令（观测口径必须与执行一致；L1 不再是 FULL_GATE_CMD）
gate_cmd_effective() {
  case "$LEVEL" in
    L0) printf 'none' ;;
    L1)
      local pkgs
      pkgs="$(printf '%s ' ${SELECTED_IMPORTS[@]+"${SELECTED_IMPORTS[@]}"})"
      pkgs="${pkgs% }"
      if [ -z "$pkgs" ]; then
        printf 'cd backend && %s build ./...' "$GO_BIN"
      else
        printf 'cd backend && %s build ./... && %s test %s -count=1 -timeout %s -p %s && %s test ./... -run %s -count=1' \
          "$GO_BIN" "$GO_BIN" "$pkgs" "$TIMEOUT" "$PARALLEL" "$GO_BIN" "'^$'"
      fi ;;
    *) printf '%s' "$FULL_GATE_CMD" ;;
  esac
}

# 实际执行范围（module=全模块 ./...，closure=闭包包列表，none=未执行）
gate_package_list_effective() {
  case "$PACKAGE_SCOPE" in
    module) printf './...' ;;
    closure) printf '%s' "$(if [ "${#PACKAGES[@]}" -eq 0 ]; then printf none; else printf '%s' "$(IFS=,; echo "${PACKAGES[*]}")"; fi)" ;;
    *) printf 'none' ;;
  esac
}

# --- 元数据 token -----------------------------------------------------------
emit_metadata() {
  printf 'GATE_SCOPE_REQUESTED=%s\n' "$SCOPE_REQ"
  printf 'GATE_SCOPE=%s\n' "$SCOPE"
  printf 'GATE_LEVEL=%s\n' "$LEVEL"
  printf 'GATE_REQUIRED_LEVEL=%s\n' "$REQUIRED_LEVEL"
  printf 'GATE_BASE=%s\n' "$BASE"
  printf 'GATE_TIA_STATE=%s\n' "$TIA_STATE"
  printf 'GATE_ESCALATED=%s\n' "$ESCALATED"
  printf 'GATE_ESCALATION_REASON=%s\n' "$ESCALATION_REASON"
  printf 'GATE_OMITTED=%s\n' "$(csv_or_none OMITTED)"
  printf 'GATE_UNRESOLVED=%s\n' "$(csv_or_none UNRESOLVED)"
  printf 'GATE_PACKAGES=%s\n' "${#PACKAGES[@]}"
  printf 'GATE_PACKAGE_SCOPE=%s\n' "$PACKAGE_SCOPE"
  printf 'GATE_PACKAGE_LIST=%s\n' "$(gate_package_list_effective)"
  printf 'GATE_CMD=%s\n' "$(gate_cmd_effective)"
  printf 'COMPILE_SMOKE=%s\n' "$COMPILE_SMOKE"
  printf 'GATE_LOCK=%s\n' "$GATE_LOCK"
  printf 'GATE_JOIN=%s\n' "$GATE_JOIN"
  printf 'GATE_FORMAL=%s\n' "$FORMAL"
  printf 'GATE_EVIDENCE=%s\n' "$EVIDENCE_PATH"
  printf 'GATE_FINGERPRINT=%s\n' "${FINGERPRINT:-none}"
}

print_plan() {
  local names total
  names="$(scan_test_names)" || return 2
  total="$(printf '%s\n' "$names" | grep -c '^Test' || true)"
  emit_prelude
  emit_plan "$total"
  printf 'TEST_DB_TARGET=%s\n' "$TEST_DB_TARGET"
  printf 'STATIC_GUARDS_ENABLED=%s\n' "$GATE_STATIC_GUARDS"
  emit_metadata
  printf 'RESULT: PASS\n'
}

# --- #3340 selftest ----------------------------------------------------------
selftest() {
  local work="$ROOT/tmp/selftest-3340"
  rm -rf "$work"
  mkdir -p "$work/tests"
  local fixture="$work/tests/fixture_test.go"
  {
    echo 'package handlers'
    echo ''
    echo 'import "testing"'
    echo ''
    local i
    for i in $(seq 1 10); do
      echo "func TestSelftest${i}(t *testing.T) {}"
      echo ''
    done
    echo 'func TestMain(m *testing.M) {}'
  } > "$fixture"

  local fake="$work/fake-go"
  cat > "$fake" <<'FAKE'
#!/usr/bin/env bash
# Deterministic go stand-in for `gate.sh --selftest` (never touches a real DB).
cmd="${1:-}"
case "$cmd" in
  build) exit 0 ;;
  list)
    printf '%s\n' tuneloop-backend/services tuneloop-backend/models
    exit 0
    ;;
  test)
    shift
    run=""
    while [ $# -gt 0 ]; do
      case "$1" in
        -run) run="${2:-}"; shift 2 ;;
        *) shift ;;
      esac
    done
    worker="${TUNELOOP_TEST_WORKER:-}"
    if [ -n "$run" ]; then
      printf 'TEST_DB_NAME=fake_test_w%s\n' "${worker:-0}"
      printf 'TEST_DB_WORKER=%s\n' "${worker:-0}"
      names="$(printf '%s' "$run" | sed -E 's/^\^?\(//; s/\)\$$//' | tr '|' '\n')"
      while IFS= read -r n; do
        [ -n "$n" ] || continue
        printf '=== RUN   %s\n' "$n"
      done <<< "$names"
      if [ -n "${FAKE_GO_FAIL_WORKER:-}" ] && [ "${worker:-0}" = "$FAKE_GO_FAIL_WORKER" ]; then
        first="$(printf '%s\n' "$names" | head -1)"
        printf -- '--- FAIL: %s (0.00s)\n' "$first"
        printf 'FAIL\ttuneloop-backend/handlers\t0.01s\n'
        exit 1
      fi
      printf 'ok  \ttuneloop-backend/handlers\t0.01s\n'
      exit 0
    fi
    printf 'ok  \ttuneloop-backend/services\t0.01s\n'
    exit 0
    ;;
  *) exit 0 ;;
esac
FAKE
  chmod +x "$fake"

  local cases=0 fails=0
  local -a case_lines=()
  case_pass() { cases=$((cases + 1)); case_lines+=("SELFTEST_CASE_${cases}=PASS"); }
  case_fail() { cases=$((cases + 1)); fails=$((fails + 1)); case_lines+=("SELFTEST_CASE_${cases}=FAIL"); }

  local rel_tests="${work#"$ROOT"/}/tests"
  local names total plan plan_file saved_test_dir
  plan_file="$work/plan.tsv"
  saved_test_dir="$TEST_DIR"
  TEST_DIR="$rel_tests"
  names="$(scan_test_names)" || return 2
  TEST_DIR="$saved_test_dir"
  total="$(printf '%s\n' "$names" | grep -c '^Test' || true)"
  printf '%s\n' "$names" | plan_shards 2 > "$plan_file"

  # 1) 选择覆盖率：10 个用例 / 2 片，Σ == TOTAL 且无重复/空片。
  if validate_plan "$total" 2 "$plan_file" >/dev/null; then case_pass; else case_fail; fi

  # 2) 丢弃一个用例必须被检出。
  tail -n +2 "$plan_file" > "$work/plan-drop.tsv"
  if validate_plan "$total" 2 "$work/plan-drop.tsv" >/dev/null; then case_fail; else case_pass; fi

  # 3) 重复用例必须被检出。
  cp "$plan_file" "$work/plan-dup.tsv"
  head -1 "$plan_file" >> "$work/plan-dup.tsv"
  if validate_plan "$total" 2 "$work/plan-dup.tsv" >/dev/null; then case_fail; else case_pass; fi

  # 4) 空分片必须被检出（2 个用例 / 5 片）。
  printf 'TestSelftest1\nTestSelftest2\n' | plan_shards 5 > "$work/plan-sparse.tsv"
  if validate_plan 2 5 "$work/plan-sparse.tsv" >/dev/null; then case_fail; else case_pass; fi

  # 5) worker 环境传递：两片各自拿到独立库名。
  local out5="$work/case5.log" rc5
  GATE_LOCK_DIR="$work/locks" GATE_STATIC_GUARDS=0 \
  GATE_HANDLERS_SHARDS=2 GATE_NPROC=2 GATE_MEM_AVAILABLE_MB=99999 \
    GATE_TEST_DIR="$rel_tests" GO_BIN="$fake" \
    bash "$0" --log "$work/case5-gate.log" >"$out5" 2>"$work/case5.err"
  rc5=$?
  if [ "$rc5" = "0" ] && grep -qx 'SHARD_DB_DISTINCT=2' "$out5"; then case_pass; else case_fail; fi

  # 6) 失败传播：任一分片失败必须整体非 0。
  local out6="$work/case6.log" rc6
  GATE_LOCK_DIR="$work/locks" GATE_STATIC_GUARDS=0 FAKE_GO_FAIL_WORKER=1 GATE_HANDLERS_SHARDS=2 GATE_NPROC=2 GATE_MEM_AVAILABLE_MB=99999 \
    GATE_TEST_DIR="$rel_tests" GO_BIN="$fake" \
    bash "$0" --log "$work/case6-gate.log" >"$out6" 2>"$work/case6.err"
  rc6=$?
  if [ "$rc6" != "0" ] && ! grep -qx 'HANDLERS_FAIL=0' "$out6"; then case_pass; else case_fail; fi

  # 7) 内存 clamp：4 请求 / 4 核 / 1500MB（显式每 worker 下限 1200MB → cap=1）→ 1 片（--print，不执行）。
  local out7="$work/case7.log" rc7
  GATE_HANDLERS_SHARDS=4 GATE_NPROC=4 GATE_MEM_AVAILABLE_MB=1500 GATE_SHARD_MIN_MEM_MB=1200 \
    GATE_TEST_DIR="$rel_tests" bash "$0" --print >"$out7" 2>"$work/case7.err"
  rc7=$?
  if [ "$rc7" = "0" ] && grep -qx 'HANDLERS_SHARDS=1' "$out7" \
     && grep -q 'WARN:HANDLERS_SHARDS_CLAMPED' "$work/case7.err"; then case_pass; else case_fail; fi

  # 8) 串行命令逐字不变。
  local out8="$work/case8.log" expected="cd backend && go build ./... && go test ./... -count=1 -timeout 30m -p 1"
  GATE_HANDLERS_SHARDS=1 GATE_TEST_DIR="$rel_tests" bash "$0" --print >"$out8" 2>/dev/null
  if grep -qxF "FULL_GATE_CMD=$expected" "$out8"; then case_pass; else case_fail; fi

  # 9) 失败集合解析：只取顶级 `--- FAIL:`，缩进子测试不计入。
  local log9="$work/case9.log" got9
  {
    printf -- '--- FAIL: TestSelftest9 (0.01s)\n'
    printf -- '    --- FAIL: TestSelftest9/sub (0.00s)\n'
    printf -- '--- FAIL: TestSelftest1 (0.02s)\n'
    printf 'FAIL\ttuneloop-backend/handlers\t0.03s\n'
  } > "$log9"
  got9="$(failset_of "$log9" | paste -sd, -)"
  printf 'SELFTEST_FAILSET_PARSE=%s\n' "$( [ "$got9" = "TestSelftest1,TestSelftest9" ] && echo 1 || echo 0)"
  if [ "$got9" = "TestSelftest1,TestSelftest9" ]; then case_pass; else case_fail; fi

  local line
  for line in "${case_lines[@]}"; do
    printf '%s\n' "$line"
  done
  printf 'SELFTEST_CASES_RUN=%s\n' "$cases"
  printf 'SELFTEST_CASES_FAIL=%s\n' "$fails"
  if [ "$fails" = "0" ]; then
    printf 'RESULT: PASS\n'
    return 0
  fi
  printf 'RESULT: FAIL\n'
  return 1
}

if [ "$SELFTEST" = "1" ]; then
  selftest
  exit $?
fi

if [ "$PRINT_ONLY" = "1" ]; then
  if [ "$SCOPE_REQ" = "changed" ]; then
    # --print 不在仓库里建目录（不落锁、不写证据、不写日志），scratch 用系统临时目录
    PW="$(mktemp -d "${TMPDIR:-/tmp}/gate-print-XXXXXX")" || exit 2
    if ! plan_changed_scope "$PW" 2>"$PW/err"; then
      cat "$PW/err" >&2
      rm -rf "$PW"
      exit 2
    fi
    rm -rf "$PW"
    REQUIRED_LEVEL="$(max_level "$LEVEL" "L0")"
  else
    LEVEL="L3"; REQUIRED_LEVEL="L3"; TIA_STATE="complete"; BASE="none"
    PACKAGE_SCOPE="module"
    PACKAGE_DIRS=("backend")
  fi
  COMMIT_SHA="$(git -C "$ROOT" rev-parse --verify HEAD 2>/dev/null || echo none)"
  CONFIG_HASH="$(compute_config_hash)"
  FINGERPRINT="$(compute_fingerprint "$CONFIG_HASH")"
  print_plan
  exit $?
fi

# ============================================================================
# 静态守卫前置阶段 (#3473) — runs before LOG/decision/scope/repo lock.
# --print / --selftest exited above; --static-only stops after this stage.
# ============================================================================
STATIC_GUARDS_RUN=0
STATIC_GUARDS_FAILED=0
STATIC_GUARDS_MISSING=0
printf 'STATIC_GUARDS_ENABLED=%s\n' "$GATE_STATIC_GUARDS"
if [ "$GATE_STATIC_GUARDS" = "1" ]; then
  STATIC_GUARDS_OUT="$(bash "$SCRIPT_DIR/run-static-guards.sh" 2>&1)"
  STATIC_GUARDS_RC=$?
  printf '%s\n' "$STATIC_GUARDS_OUT"
  STATIC_GUARDS_RUN="$(printf '%s\n' "$STATIC_GUARDS_OUT" | sed -n 's/^GUARDS_RUN=//p' | tail -1)"
  STATIC_GUARDS_FAILED="$(printf '%s\n' "$STATIC_GUARDS_OUT" | sed -n 's/^GUARDS_FAILED=//p' | tail -1)"
  STATIC_GUARDS_MISSING="$(printf '%s\n' "$STATIC_GUARDS_OUT" | sed -n 's/^GUARDS_MISSING=//p' | tail -1)"
  is_uint "$STATIC_GUARDS_RUN" || STATIC_GUARDS_RUN=0
  is_uint "$STATIC_GUARDS_FAILED" || STATIC_GUARDS_FAILED=0
  is_uint "$STATIC_GUARDS_MISSING" || STATIC_GUARDS_MISSING=0
  if [ "$STATIC_GUARDS_RC" != "0" ] && [ "$STATIC_GUARDS_FAILED" = "0" ]; then
    STATIC_GUARDS_FAILED=1
  fi
fi
printf 'STATIC_GUARDS_RUN=%s\n' "$STATIC_GUARDS_RUN"
printf 'STATIC_GUARDS_MISSING=%s\n' "$STATIC_GUARDS_MISSING"
# Keep STATIC_GUARDS_FAILED immediately before RESULT so the pre-ready P5
# failure tail (last 3 lines) always carries the guard failure token.
printf 'STATIC_GUARDS_FAILED=%s\n' "$STATIC_GUARDS_FAILED"
if [ "$STATIC_GUARDS_FAILED" != "0" ]; then
  printf 'RESULT: FAIL\n'
  exit 1
fi
if [ "$STATIC_ONLY" = "1" ]; then
  printf 'RESULT: PASS\n'
  exit 0
fi

# ============================================================================
# 执行路径
# ============================================================================
if [ -n "$LOG" ]; then :; else
  mkdir -p "$ROOT/tmp" 2>/dev/null || true
  LOG="$ROOT/tmp/gate-$(date -u +%Y%m%dT%H%M%SZ)-$$.log"
fi
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true
RSS_FILE="$(mktemp "${TMPDIR:-/tmp}/gate-rss-XXXXXX")" || RSS_FILE=""
if probe_time_bin && [ -n "$RSS_FILE" ]; then RSS_SOURCE="probe-ok"; else RSS_SOURCE="none"; fi

# --- D7: 决策 / 豁免校验（执行前；失败不取锁、不执行、不写证据） --------------
if [ -n "$DECISION_FILE" ] && [ -n "$OVERRIDE_FILE" ]; then
  echo "ERROR:GATE_DECISION_CONFLICT both decision and owner-override given" >&2
  exit 2
fi
if [ -n "$DECISION_FILE" ]; then
  validate_decision || exit 2
  FORMAL=1
  REQUIRED_LEVEL="$DECISION_REQUIRED"
elif [ -n "$OVERRIDE_FILE" ]; then
  validate_owner_override || exit 2
  FORMAL=1
  REQUIRED_LEVEL="$DECISION_REQUIRED"
else
  FORMAL=0
  REQUIRED_LEVEL="none"
  echo "WARN:GATE_ADHOC_NO_DECISION" >&2
fi

# --- scope 规划 -------------------------------------------------------------
if [ "$SCOPE" = "all" ]; then
  LEVEL="L3"
  TIA_STATE="complete"
  PACKAGE_SCOPE="module"
  PACKAGE_DIRS=("backend")
  if [ "$FORMAL" = "1" ] && [ -n "${DECISION_REQUIRED:-}" ] && [ "$DECISION_REQUIRED" != "none" ]; then
    REQUIRED_LEVEL="$DECISION_REQUIRED"
  fi
else
  PW="$(mktemp -d "${TMPDIR:-/tmp}/gate-changed-XXXXXX")" || exit 2
  if ! plan_changed_scope "$PW" 2>"$PW/err"; then
    cat "$PW/err" >&2
    rm -rf "$PW"
    exit 2
  fi
  rm -rf "$PW"
  # 决策的 changed_files_hash 必须与当前改动集一致（D7）
  if [ "$FORMAL" = "1" ] && [ "$DECISION_ID_SRC" = "verify-request" ]; then
    cur_tmp="$(mktemp "${TMPDIR:-/tmp}/gate-chash-XXXXXX")"
    collect_changed_paths "$cur_tmp"
    cur_hash="$(sha256sum "$cur_tmp" | awk '{print $1}')"
    rm -f "$cur_tmp"
    if [ -n "${DEC_CHANGED_HASH:-}" ] && [ "$cur_hash" != "$DEC_CHANGED_HASH" ]; then
      echo "ERROR:GATE_DECISION_CHANGED_FILES_MISMATCH decision=${DEC_CHANGED_HASH} current=${cur_hash}" >&2
      exit 2
    fi
  fi
  if [ "$FORMAL" = "1" ] && [ "$DECISION_REQUIRED" != "none" ] \
     && [ "$(rank "$DECISION_REQUIRED")" -gt "$(rank "$LEVEL")" ]; then
    LEVEL="$DECISION_REQUIRED"
    ESCALATED=1
    [ "$ESCALATION_REASON" = "none" ] && ESCALATION_REASON="decision_required_level"
    if [ "$LEVEL" = "L3" ]; then PACKAGE_SCOPE="module"; fi
  fi
  if [ "$LEVEL" = "L3" ] && [ "${#PACKAGE_DIRS[@]}" -eq 0 ]; then
    # 升级到 L3 时按全量范围记录闭包（backend 全模块）
    PACKAGE_DIRS=("backend")
  fi
  if [ "$FORMAL" = "1" ] && [ "$DECISION_REQUIRED" = "none" ]; then REQUIRED_LEVEL="$LEVEL"; fi
fi
if [ "$FORMAL" = "0" ]; then REQUIRED_LEVEL="$LEVEL"; fi
if [ "$LEVEL" = "L3" ] && [ "${#PACKAGE_DIRS[@]}" -eq 0 ]; then PACKAGE_DIRS=("backend"); fi

COMMIT_SHA="$(git -C "$ROOT" rev-parse --verify HEAD 2>/dev/null || echo none)"
CONFIG_HASH="$(compute_config_hash)"
FINGERPRINT="$(compute_fingerprint "$CONFIG_HASH")"
EVIDENCE_ID="gate-$(printf '%s' "$COMMIT_SHA" | cut -c1-12)-${LEVEL}-$(printf '%s' "$FINGERPRINT" | cut -c1-12)"

# --- 锁 / Join（L0 与 --print 除外） ---------------------------------------
LOCK_KEY="$(repo_key)"
LOCK_PATH="$(lock_dir)/gate-${LOCK_KEY}.lock"
JOIN_PATH="$(join_file_path "$FINGERPRINT")"

if [ "$LEVEL" != "L0" ]; then
  if [ -n "$EVIDENCE_OUT" ] && command -v jq >/dev/null 2>&1; then
    join_probe "$JOIN_PATH" "$EVIDENCE_OUT"
  fi
  if [ "$JOIN_MODE" = "join" ]; then
    jrc="$(join_wait "$JOIN_PATH" "$LOCK_TIMEOUT")"
    if [ "$jrc" = "75" ]; then
      echo "ERROR:GATE_JOIN_TIMEOUT fingerprint=$FINGERPRINT" >&2
      exit 75
    fi
    leader_ev="$(jq -r '.evidence_path // ""' "$JOIN_PATH" 2>/dev/null)"
    if [ -n "$leader_ev" ] && [ -r "$leader_ev" ]; then
      mkdir -p "$(dirname "$EVIDENCE_OUT")" 2>/dev/null || true
      cp "$leader_ev" "$EVIDENCE_OUT" 2>/dev/null || true
    fi
    RC="$jrc"
    EVIDENCE_PATH="$EVIDENCE_OUT"
    COMPILE_SMOKE=1
    GATE_JOIN="joined"
  else
    acquire_lock "$LOCK_PATH"
    LRC=$?
    if [ "$LRC" = "75" ]; then exit 75; fi
    [ "$LRC" = "0" ] || exit "$LRC"
    # 取锁后二次探测：并发请求已由 leader 完成 → 直接复用，不重复执行
    if [ -n "$EVIDENCE_OUT" ] && command -v jq >/dev/null 2>&1; then
      join_probe "$JOIN_PATH" "$EVIDENCE_OUT"
      if [ "$JOIN_MODE" = "reuse" ]; then
        leader_ev="$(jq -r '.evidence_path // ""' "$JOIN_PATH" 2>/dev/null)"
        if [ -n "$leader_ev" ] && [ -r "$leader_ev" ]; then
          mkdir -p "$(dirname "$EVIDENCE_OUT")" 2>/dev/null || true
          cp "$leader_ev" "$EVIDENCE_OUT" 2>/dev/null || true
          RC="$(jq -r '.rc // 0' "$JOIN_PATH" 2>/dev/null)"
          EVIDENCE_PATH="$EVIDENCE_OUT"
          COMPILE_SMOKE=1
          GATE_JOIN="reused"
          release_lock
          emit_prelude
          emit_plan 0
          printf 'TEST_DB_TARGET=%s\n' "$TEST_DB_TARGET"
          printf 'GATE_LOG=%s\n' "$LOG"
          emit_metadata
          printf 'DURATION_SEC=0\nMAX_RSS_MB=0\nRSS_SOURCE=none\nHOST_LOAD1=%s\nPG_CONNECTIONS=%s\n' \
            "$(host_load1)" "$(pg_connections)"
          printf 'FULL_SUITE_EXIT=%s\n' "$RC"
          printf 'RESULT: %s\n' "$( [ "$RC" = "0" ] && echo PASS || echo FAIL)"
          exit "$RC"
        fi
      fi
    fi
    if [ -n "$EVIDENCE_OUT" ] && command -v jq >/dev/null 2>&1; then
      attempt="$(jq -r '.attempt // 0' "$JOIN_PATH" 2>/dev/null || echo 0)"
      is_uint "$attempt" || attempt=0
      if [ "$JOIN_MODE" = "takeover" ]; then attempt=$((attempt + 1)); else attempt=1; fi
      write_join_state "$JOIN_PATH" running "$$" 0 "" "$attempt"
    fi
  fi
fi

# --- D3 判定顺序第 1 条：被测命令是否可启动 --------------------------------
# go 不存在 / 不可执行 → 执行器错误（status=ERROR、decision_status=UNKNOWN），
# 不得记成「测试失败」（那会把环境问题伪装成代码问题）。
if [ "$LEVEL" != "L0" ] && [ "$GATE_JOIN" != "joined" ] && [ "$GATE_JOIN" != "reused" ]; then
  if ! command -v "$GO_BIN" >/dev/null 2>&1; then
    echo "ERROR:GATE_EXECUTOR_NOT_FOUND bin=$GO_BIN" >&2
    EXECUTOR_ERROR=1
    printf 'ERROR:GATE_EXECUTOR_NOT_FOUND bin=%s\n' "$GO_BIN" >"$LOG" 2>/dev/null || true
  fi
fi

START="$(date +%s)"

if [ "$LEVEL" = "L0" ]; then
  : >"$LOG"
  RC=0
  COMPILE_SMOKE=0
  SHARDED_DB_DISTINCT=-; SHARD_OVERLAP=-; SHARD_COVERAGE_OK=-; SHARD_DUP=-
  SHARD_CLONE_ERROR=0; SQLSTATE_57P01_COUNT=0; HANDLERS_FAIL=0
  HANDLERS_TESTS_RUN=-; TESTS_RUN_EQ_TOTAL=-; HANDLERS_WALL_SEC=-
  TOTAL_RUN=0
  RSS_SOURCE="none"; MAX_RSS_MB=0
elif [ "$GATE_JOIN" = "joined" ] || [ "$GATE_JOIN" = "reused" ]; then
  SHARDED_DB_DISTINCT=-; SHARD_OVERLAP=-; SHARD_COVERAGE_OK=-; SHARD_DUP=-
  SHARD_CLONE_ERROR=0; SQLSTATE_57P01_COUNT=0; HANDLERS_FAIL=0
  HANDLERS_TESTS_RUN=-; TESTS_RUN_EQ_TOTAL=-; HANDLERS_WALL_SEC=-
  RSS_SOURCE="none"; MAX_RSS_MB=0
elif [ "$EXECUTOR_ERROR" = "1" ]; then
  # 执行器缺失：不执行任何测试命令，保持 fail-closed（RC!=0 → RESULT: FAIL）
  RC=1
  COMPILE_SMOKE=0
  SHARDED_DB_DISTINCT=-; SHARD_OVERLAP=-; SHARD_COVERAGE_OK=-; SHARD_DUP=-
  SHARD_CLONE_ERROR=0; SQLSTATE_57P01_COUNT=0; HANDLERS_FAIL=0
  HANDLERS_TESTS_RUN=-; TESTS_RUN_EQ_TOTAL=-; HANDLERS_WALL_SEC=-
  TOTAL_RUN=0
  RSS_SOURCE="none"; MAX_RSS_MB=0
elif [ "$LEVEL" = "L1" ]; then
  run_l1_scope
else
  run_all_scope
  ALL_RC=$?
  if [ "$ALL_RC" != "0" ]; then
    exit "$ALL_RC"
  fi
fi

# 「被测命令未能启动」的第二种形态：构建进程创建失败（127）。go list 已成功，
# 说明规划期执行器可用，但执行期二进制不可用/不可执行——这仍是执行器错误，
# 不能伪装成测试失败。
if [ "$EXECUTOR_ERROR" = "0" ] && [ "$RC" = "127" ]; then
  EXECUTOR_ERROR=1
  echo "ERROR:GATE_EXECUTOR_SPAWN_FAILED rc=127" >&2
fi

# RSS 来源归一：probe-ok 只是「可以观测」的内部标记，产物只允许 gnu-time|none
case "$RSS_SOURCE" in
  probe-ok|gnu-time) RSS_SOURCE="gnu-time" ;;
  *) RSS_SOURCE="none" ;;
esac

DUR=$(( $(date +%s) - START ))

# --- 结果模型（D3）：required_level / decision_status / assurance -----------
if [ "$LEVEL" = "L3" ]; then
  COMBINATION="verified_by_L3"
else
  COMBINATION="not_verified"
fi

if [ -z "$REQUIRED_LEVEL" ]; then REQUIRED_LEVEL="$LEVEL"; fi

if [ "$EXECUTOR_ERROR" = "1" ]; then
  # D3 判定顺序第 1 条：执行器/环境错误 → status=ERROR（不是「测试未通过」）
  GSTATUS="ERROR"
elif [ "$RC" != "0" ]; then
  GSTATUS="FAIL"
else
  GSTATUS="PASS"
fi

if [ "$FORMAL" = "0" ]; then
  DECISION_STATUS="UNVERIFIED"
elif [ "$GSTATUS" = "ERROR" ]; then
  DECISION_STATUS="UNKNOWN"
elif [ "$LEVEL" = "L0" ]; then
  DECISION_STATUS="NOT_APPLICABLE"
elif [ "$GSTATUS" = "FAIL" ]; then
  DECISION_STATUS="INSUFFICIENT"
elif [ "$TIA_STATE" = "incomplete" ] || [ "$ESCALATED" = "1" ] || [ "${#UNRESOLVED_CHANGES[@]}" -gt 0 ]; then
  DECISION_STATUS="INSUFFICIENT"
elif [ "$REQUIRED_LEVEL" = "L3" ] && [ "$COMBINATION" != "verified_by_L3" ]; then
  DECISION_STATUS="INSUFFICIENT"
else
  DECISION_STATUS="SATISFIED"
fi

# --- Evidence v1（D5；仅 --evidence-out） ----------------------------------
ASSURANCE_COMPILE="not_verified"
ASSURANCE_CHANGED="not_verified"
ASSURANCE_REVERSE="not_verified"
ASSURANCE_BIZ="not_verified"
ASSURANCE_FULL="not_verified"
case "$LEVEL" in
  L1)
    ASSURANCE_COMPILE="verified"; ASSURANCE_CHANGED="verified"; ASSURANCE_REVERSE="verified" ;;
  L2)
    ASSURANCE_COMPILE="verified"; ASSURANCE_CHANGED="verified"; ASSURANCE_REVERSE="verified"
    ASSURANCE_BIZ="verified" ;;
  L3)
    ASSURANCE_COMPILE="verified"; ASSURANCE_CHANGED="verified"; ASSURANCE_REVERSE="verified"
    ASSURANCE_BIZ="verified"; ASSURANCE_FULL="verified" ;;
esac
if [ "$GSTATUS" = "FAIL" ]; then
  : # assurance 描述「该等级的验证轴是否被实际执行」，失败由 status/decision_status 承载
fi

if [ -n "$EVIDENCE_OUT" ] && command -v jq >/dev/null 2>&1 \
   && [ "$GATE_JOIN" != "joined" ] && [ "$GATE_JOIN" != "reused" ]; then
  EVID_OUT="$EVIDENCE_OUT"
  if [ "$DECISION_ID_SRC" = "owner-override" ]; then
    case "$EVID_OUT" in
      *.*) EVID_OUT="${EVID_OUT%.*}.owner-override.${EVID_OUT##*.}" ;;
      *) EVID_OUT="${EVID_OUT}.owner-override" ;;
    esac
  fi
  PACKAGES_JSON="$(printf '%s\n' ${PACKAGES[@]+"${PACKAGES[@]}"} | jq -R -s 'split("\n") | map(select(length > 0))')"
  DIRS_JSON="$(printf '%s\n' ${PACKAGE_DIRS[@]+"${PACKAGE_DIRS[@]}"} | jq -R -s 'split("\n") | map(select(length > 0))')"
  OMITTED_JSON="$(printf '%s\n' ${OMITTED[@]+"${OMITTED[@]}"} | jq -R -s 'split("\n") | map(select(length > 0))')"
  UNRES_JSON="$(printf '%s\n' ${TIA_UNRESOLVED[@]+"${TIA_UNRESOLVED[@]}"} | jq -R -s 'split("\n") | map(select(length > 0))')"
  # D9 的非 Go 映射缺口与 D2 的 TIA 依赖缺口是两个语义：前者只写 unresolved_changes，
  # 后者才写 tia.unresolved_dependencies（否则 complete + 非空依赖会被自家 lint 判红）。
  UNRES_CHANGES_JSON="$(printf '%s\n' ${UNRESOLVED_CHANGES[@]+"${UNRESOLVED_CHANGES[@]}"} | jq -R -s 'split("\n") | map(select(length > 0))')"
  # 非 Go impact：逐路径列出（单一分类器 gate-impact-map.sh），绝不省略
  IMPACTS_JSON="[]"
  if [ "$SCOPE" = "changed" ]; then
    imp_tmp="$(mktemp "${TMPDIR:-/tmp}/gate-impact-XXXXXX")"
    collect_changed_paths "$imp_tmp"
    if [ -s "$imp_tmp" ]; then
      imp_map="$(bash "$SCRIPT_DIR/gate-impact-map.sh" --file "$imp_tmp" 2>/dev/null || true)"
      if [ -n "$imp_map" ]; then
        IMPACTS_JSON="$(printf '%s\n' "$imp_map" | jq -R -s '
          split("\n") | map(select(length > 0)) | map(split("\t"))
          | map(select(.[1] != "go_package"))
          | map({path: .[0], category: .[1], action: .[2],
                 covered: (if .[1] == "docs_only" then "n/a" else "not_verified" end)})')"
      fi
    fi
    rm -f "$imp_tmp"
  fi
  jq -n \
    --arg evidence_id "$EVIDENCE_ID" --arg commit "$COMMIT_SHA" --arg base "$BASE" \
    --arg scope_requested "$SCOPE_REQ" --arg scope "$SCOPE" \
    --arg level "$LEVEL" --arg required_level "$REQUIRED_LEVEL" \
    --arg status "$GSTATUS" --arg decision_status "$DECISION_STATUS" \
    --arg tia_state "$TIA_STATE" --arg coverage_claim "$(case "$TIA_STATE" in complete) echo exact ;; conservative) echo over_approximation ;; *) echo unknown ;; esac)" \
    --arg escalated "$ESCALATED" --arg escalation_reason "$ESCALATION_REASON" \
    --arg a_compile "$ASSURANCE_COMPILE" --arg a_changed "$ASSURANCE_CHANGED" \
    --arg a_reverse "$ASSURANCE_REVERSE" --arg a_biz "$ASSURANCE_BIZ" \
    --arg a_full "$ASSURANCE_FULL" --arg combination "$COMBINATION" \
    --argjson packages "$PACKAGES_JSON" --argjson package_dirs "$DIRS_JSON" \
    --argjson omitted "$OMITTED_JSON" --argjson unresolved "$UNRES_JSON" \
    --argjson unresolved_changes "$UNRES_CHANGES_JSON" \
    --argjson impacts "$IMPACTS_JSON" \
    --arg selector "$(case "$LEVEL" in L0) echo none ;; L1) echo tia-v1:targeted+compile_smoke ;; *) echo all ;; esac)" \
    --arg selector_revision "tia-v1" \
    --arg runner_revision "$(sha256sum "$0" 2>/dev/null | awk '{print substr($1,1,12)}')" \
    --arg environment_revision "$(uname -srm 2>/dev/null || echo unknown)" \
    --arg config_hash "$CONFIG_HASH" \
    --arg formal "$( [ "$FORMAL" = "1" ] && echo true || echo false)" \
    --arg decision_source "$DECISION_ID_SRC" \
    --arg decision_id "$DECISION_ID" --arg decision_hash "$DECISION_HASH" \
    --arg decision_required "$DECISION_REQUIRED" \
    --arg decision_scope "${DEC_SCOPE:-$SCOPE}" \
    --arg decision_expires "$DECISION_EXPIRES" \
    --argjson owner_override "$OWNER_OVERRIDE_JSON" \
    --argjson duration "$DUR" --argjson max_rss "$MAX_RSS_MB" --arg rss_source "$RSS_SOURCE" \
    --arg host_load "$(host_load1)" --arg pg "$(pg_connections)" \
    --arg timestamp "$(now_iso)" \
    '{
      schema_version: "gate-evidence-v1",
      evidence_id: $evidence_id,
      commit: $commit,
      base: $base,
      scope_requested: $scope_requested,
      scope: $scope,
      level: $level,
      required_level: $required_level,
      status: $status,
      decision_status: $decision_status,
      tia: {
        status: $tia_state,
        unresolved_dependencies: $unresolved,
        expansion_rules: (if $tia_state == "conservative" then ["root_package_dependency_closure"] else [] end),
        coverage_claim: $coverage_claim
      },
      escalated: ($escalated == "1"),
      escalation_reason: $escalation_reason,
      assurance: {
        compile: $a_compile,
        changed_packages: $a_changed,
        reverse_dependencies: $a_reverse,
        business_integration: $a_biz,
        full_regression: $a_full
      },
      combination_assurance: {
        status: $combination,
        covered_interfaces: [],
        covered_flows: (if $combination == "verified_by_L3" then ["full_regression"] else [] end)
      },
      packages: $packages,
      package_dirs: $package_dirs,
      omitted: $omitted,
      unresolved_changes: $unresolved_changes,
      non_go_impacts: $impacts,
      test_selector: $selector,
      selector_revision: $selector_revision,
      runner_revision: $runner_revision,
      environment_revision: $environment_revision,
      config_hash: $config_hash,
      flow_contract_revision: null,
      formal: ($formal == "true"),
      decision: {
        source: $decision_source,
        decision_id: $decision_id,
        decision_hash: $decision_hash,
        required_level: (if $decision_required == "none" then null else $decision_required end),
        scope: $decision_scope,
        expires_at: (if $decision_expires == "null" then null else $decision_expires end)
      },
      owner_override: $owner_override,
      duration_sec: $duration,
      max_rss_mb: $max_rss,
      rss_source: $rss_source,
      host_load1: (if $host_load == "none" then 0 else ($host_load | tonumber) end),
      pg_connections: (if $pg == "none" then "none" else ($pg | tonumber) end),
      timestamp: $timestamp
    }' >"$EVID_OUT.tmp.$$" 2>/dev/null \
    && mv "$EVID_OUT.tmp.$$" "$EVID_OUT" 2>/dev/null \
    && EVIDENCE_PATH="$EVID_OUT" || { rm -f "$EVID_OUT.tmp.$$" 2>/dev/null; EVIDENCE_PATH="none"; }
  [ -n "$RSS_FILE" ] && rm -f "$RSS_FILE" 2>/dev/null || true
fi

# Join 状态必须在证据落地**之后**收口：否则等待者会看到「completed + 证据路径不存在」
# 而被判成新 leader 重复执行。
if [ -n "$JOIN_PATH" ] && [ -n "$EVIDENCE_OUT" ] && command -v jq >/dev/null 2>&1 \
   && [ "$GATE_JOIN" != "joined" ] && [ "$GATE_JOIN" != "reused" ]; then
  write_join_state "$JOIN_PATH" "$( [ "$RC" = "0" ] && echo completed || echo failed )" \
    "$$" "$RC" "$EVIDENCE_PATH" 1
fi
release_lock

# Budget report: slowest package duration parsed from the go test summary lines
# (`ok|FAIL <pkg> <sec>s`). No matching line (e.g. build failure) means the
# budget is not the reason for this failure: report `none` and BUDGET_OK=1.
BUDGET_LINE="$(awk '
  /^(ok|FAIL)[ \t]+/ {
    sec = $3
    if (sec ~ /^[0-9]+(\.[0-9]+)?s$/) {
      sub(/s$/, "", sec)
      v = sec + 0
      if (!found || v > max) { found = 1; max = v; pkg = $2 }
    }
  }
  END { if (found) printf "%s %d\n", pkg, int(max); else print "none 0" }
' "$LOG" 2>/dev/null || true)"
[ -n "$BUDGET_LINE" ] || BUDGET_LINE="none 0"
read -r SLOWEST_PKG SLOWEST_PKG_SEC <<<"$BUDGET_LINE"
case "$SLOWEST_PKG_SEC" in ''|*[!0-9]*) SLOWEST_PKG_SEC=0 ;; esac
MARGIN_PCT=0
BUDGET_OK=1
if [ "$SLOWEST_PKG_SEC" -gt 0 ]; then
  MARGIN_PCT=$(( SLOWEST_PKG_SEC * 100 / LIMIT_SEC ))
  [ "$MARGIN_PCT" -lt "$TIGHT_PCT" ] || BUDGET_OK=0
fi

emit_prelude
emit_plan "$TOTAL_RUN"
if [ "$SHARDS_EFF" -gt 1 ]; then
  printf 'HANDLERS_TESTS_RUN=%s\n' "${HANDLERS_TESTS_RUN:--}"
  printf 'TESTS_RUN_EQ_TOTAL=%s\n' "${TESTS_RUN_EQ_TOTAL:--}"
  printf 'SHARD_COVERAGE_OK=%s\n' "${SHARD_COVERAGE_OK:--}"
  printf 'SHARD_DUP=%s\n' "${SHARD_DUP:--}"
  printf 'SHARD_DB_DISTINCT=%s\n' "${SHARDED_DB_DISTINCT:--}"
  printf 'SHARD_OVERLAP=%s\n' "${SHARD_OVERLAP:--}"
  printf 'SHARD_CLONE_ERROR=%s\n' "${SHARD_CLONE_ERROR:-0}"
  printf 'SQLSTATE_57P01_COUNT=%s\n' "${SQLSTATE_57P01_COUNT:-0}"
  printf 'HANDLERS_FAIL=%s\n' "${HANDLERS_FAIL:-0}"
  printf 'HANDLERS_WALL_SEC=%s\n' "${HANDLERS_WALL_SEC:--}"
else
  printf 'SQLSTATE_57P01_COUNT=%s\n' "${SQLSTATE_57P01_COUNT:-0}"
  printf 'HANDLERS_FAIL=%s\n' "${HANDLERS_FAIL:-0}"
fi

printf 'GATE_LOG=%s\n' "$LOG"
printf 'TEST_DB_TARGET=%s\n' "$TEST_DB_TARGET"
emit_metadata
printf 'GATE_DECISION_STATUS=%s\n' "$DECISION_STATUS"
printf 'GATE_COMBINATION_ASSURANCE=%s\n' "$COMBINATION"
printf 'MAX_RSS_MB=%s\n' "$MAX_RSS_MB"
printf 'RSS_SOURCE=%s\n' "$RSS_SOURCE"
printf 'HOST_LOAD1=%s\n' "$(host_load1)"
printf 'PG_CONNECTIONS=%s\n' "$(pg_connections)"
printf 'FULL_SUITE_EXIT=%s\n' "$RC"
printf 'DURATION_SEC=%s\n' "$DUR"
printf 'SLOWEST_PKG=%s\n' "$SLOWEST_PKG"
printf 'SLOWEST_PKG_SEC=%s\n' "$SLOWEST_PKG_SEC"
printf 'GATE_BUDGET_LIMIT_SEC=%s\n' "$LIMIT_SEC"
printf 'BUDGET_MARGIN_PCT=%s\n' "$MARGIN_PCT"
printf 'BUDGET_OK=%s\n' "$BUDGET_OK"
if [ "$BUDGET_OK" = "0" ]; then
  echo "WARN:GATE_BUDGET_TIGHT slowest=${SLOWEST_PKG} sec=${SLOWEST_PKG_SEC} limit=${LIMIT_SEC} pct=${MARGIN_PCT} threshold=${TIGHT_PCT}" >&2
fi
if [ "$RC" = "0" ]; then
  printf 'RESULT: PASS\n'
else
  printf 'RESULT: FAIL\n'
fi
exit "$RC"
