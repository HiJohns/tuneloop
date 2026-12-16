#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3126.sh — evidence runner for #3126
#   两族根因：(A) 顾客域下单用例夹具携带 tid/oid → #2964 的 IsStaffContext 恒真
#   → `POST /api/user/orders` 全部 403 + 40312（8 个用例）；
#   (B) `TestErrorCopy2771_BatchImport` 仍断言绑定失败码 40001（#2878 起为 40002）。
#
# 用法：bash scripts/verify-3126.sh <r0|r1|r2|r3|r4|r5|r6|r7>
#   r0  docs/evidence/3126/R0-baseline-red.txt
#       修前形态可复现红：用 `-overlay` 把 6 个测试文件换回 `FIX_REF^` 版本
#       （生产代码不变），跑 9 个目标用例：
#       RED_GATE_40312_TESTS / RED_STALE_ASSERT_TESTS / RED_TOTAL_FAIL /
#       RED_UNEXPECTED_PASS
#   r1  docs/evidence/3126/R1-target-green.txt
#       修后 9 个目标用例（真实 gin 路由 + 真实 handler + 一次性测试库）：
#       TARGET_TOP_PASS / TARGET_EXIT / GREEN_40312_HITS
#   r2  docs/evidence/3126/R2-neighbors.txt
#       邻居 7 个用例（./handlers + ./middleware 一条命令）：
#       NEIGHBOR_EXIT / NEIGHBOR_FAILS / NEIGHBOR_STAFF_GATE_PASS
#   r3  docs/evidence/3126/R3-fixture-guard.txt
#       夹具守卫（不连库）：GUARD_EXIT / GUARD_NOT_STAFF / GUARD_STAFF_TRUE /
#       GUARD_LEGACY_TRAP
#   r4  docs/evidence/3126/R4-build.txt
#       编译 + 全包编译冒烟：BUILD_EXIT / COMPILE_SMOKE_EXIT
#   r5  docs/evidence/3126/R5-1762-order-fixtures.txt
#       #1762 顾客域下单同类路径（3 例）：修前 `-overlay` 换回该文件后
#       RED_1762_403_TESTS / RED_1762_UNEXPECTED_PASS；修后
#       TARGET_1762_PASS / GREEN_40312_HITS
#   r6  docs/evidence/3126/R6-family-sweep.txt
#       族级清扫 `-run '^(TestCreateOrder.*|TestBatchCreateOrder.*)$'`：
#       FAMILY_FAILS / FAMILY_TESTS_EXECUTED
#   r7  docs/evidence/3126/R7-plan-source.txt
#       四源一致（计划评论 / plan.md / gate / evidence 的 plan_sha256）：
#       PLAN_SOURCE_OK / PLAN_SOURCE_MISSING
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账）。token 的唯一源是计划 `## Evidence Contract`。
#   * `verify_lib_finish` 对账**全部**合同行，首轮中间态 `RESULT: FAIL` 属预期
#     （兄弟产物未落盘）；8 份产物齐备后再跑一遍即全绿。
#   * 只用一次性测试库（127.0.0.1:15433 / tuneloop_test_3126），不碰开发库。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：全量由 pre-ready P5 baseline 差分承担。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="17511240e77ec2e036b560624b83793e9308ddd8"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r0|r1|r2|r3|r4|r5|r6|r7) ;;
  *)
    sed -n '2,44p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3126
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# 零用例守卫（#2852/#2918）：GTG_DISABLE 只关闭运行期 `go()` 包装器（重命令走
# heavy-run 子进程）；「这次到底跑了几个用例」仍由显式 `gtg_verify_log` 判定。
GTG_DISABLE=1
# shellcheck disable=SC1091
. "$REPO/scripts/go-test-guard.sh"
# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

# heavy CMD... —— 单条重命令走 host 锁；无 heavy-run 时直接执行。
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 红样基准（r0 / r5 的 -overlay 输入）：默认 `FIX_REF^`。
# 第二轮起 Issue 内会有多个 fix commit，`FIX_REF^` 可能已含前一轮的修复，
# 此时须显式给 `RED_BASE_REF=<修前 trunk>` 才能取到真正的「修前形态」。
# provenance 仍锚定 FIX_REF（P14），红样基准只影响 overlay 输入。
RED_BASE_REF="${RED_BASE_REF:-$(git rev-parse "$FIX_REF")^}"
RED_BASE_SHA="$(git rev-parse "$RED_BASE_REF")" || {
  echo "ERROR: RED_BASE_REF=$RED_BASE_REF is not a commit" >&2
  exit 2
}

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# 修复前版本的 6 个测试文件（r0 的 -overlay 输入；生产代码不在替换范围）。
TEST_FILES=(
  "backend/handlers/deposit_waiver_1867_test.go"
  "backend/handlers/deposit_tiers_2321_test.go"
  "backend/handlers/payscore_path_2332_test.go"
  "backend/handlers/integration_test.go"
  "backend/handlers/user_rental_test.go"
  "backend/handlers/error_copy_2771_test.go"
)

# 9 个目标用例：8 个门控类（修前 40312）+ 1 个陈旧断言（修前 40001 vs 40002）。
GATE_TESTS=(
  "TestDepositTiers_2321_Single"
  "TestDepositTiers_2321_BatchMixed"
  "TestDepositTiers_2321_OrderDetailExposesReducedFields"
  "TestCreateOrder_DepositWaiverGate"
  "TestBatchCreateOrder_DepositWaiverGate"
  "TestIntegration_Scenario1_RentalClosedLoop"
  "TestPayscorePath"
  "TestCreateRentalOrder"
)
STALE_TEST="TestErrorCopy2771_BatchImport"
TARGET_RE="$(printf '%s|%s' "$(IFS='|'; printf '%s' "${GATE_TESTS[*]}")" "$STALE_TEST")"

# 邻居用例（门控正向 / 顾客推导 / 侧效应 / 门控单测）。
NEIGHBOR_RE='^(TestCreateOrderStaffGate2964|TestIsStaffContext2964|TestGuestCreateOrder_TenantDerivedFromInstrument|TestBatchCreateOrder2512_GuestOrgFromSiteAndReject|TestOutboundSessionAutoCreatedOnCreateOrder|TestDepositWaiverEligibilityRules|TestDepositTiers_2321_RejectsReducedAboveFull)$'

# R5（Rev 2）：#1762 顾客域下单同类路径 —— 与 R0/R1 同族但单列承接，
# 不并入 R0/R1 的计数（D11）。
T1762_FILE="backend/handlers/user_rental_1762_test.go"
T1762_TESTS=(
  "TestCreateOrder_RentDaysOverridesEndDate"
  "TestCreateOrder_NoRentDays_LegacyPath"
  "TestBatchCreateOrder_RentDaysOverridesEndDate"
)
T1762_RE="$(IFS='|'; printf '%s' "${T1762_TESTS[*]}")"

# R6（Rev 2）：族级清扫 —— 覆盖 pre-ready P5 的 subset 盲区（baseline 与 HEAD
# 同时为红的用例不触发 new-failure）。
FAMILY_RE='^(TestCreateOrder.*|TestBatchCreateOrder.*)$'

test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3126}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3126}"
  # #3126：/tmp 是 tmpfs（本机可用 <1GB），ld 链接会 ENOSPC。构建临时目录与缓存
  # 放 $HOME/.cache（build cache 不是证据，不进仓库因此不影响 dirty 判定）。
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }
int_or_zero() { case "${1:-}" in ''|*[!0-9]*) printf '0' ;; *) printf '%s' "$1" ;; esac; }

# segment <log> <test-name> —— 截取单个顶层用例的输出段（含子用例行）。
segment() { # <log> <test-name> <out>
  awk -v t="$2" '
    $0 == "=== RUN   " t { inseg = 1 }
    inseg { print }
    inseg && /^--- (PASS|FAIL|SKIP): / { exit }
  ' "$1" > "$3"
}

if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
printf 'FIX_REF=%s\n' "$(git rev-parse "$FIX_REF")"
printf 'RED_BASE_REF=%s\n' "$RED_BASE_SHA"

case "$MODE" in
  r0)
    # ── 修前形态红样：-overlay 只替换 6 个测试文件，生产代码保持修后版本 ──────
    test_db_env
    PRE_DIR="$WORK/prefix"
    mkdir -p "$PRE_DIR"
    {
      printf '{"Replace": {'
      sep=""
      for f in "${TEST_FILES[@]}"; do
        dst="$PRE_DIR/$(basename "$f")"
        git show "$RED_BASE_SHA:$f" > "$dst" || {
          echo "ERROR: cannot read $f at RED_BASE_REF=$RED_BASE_REF" >&2
          exit 2
        }
        printf '%s\n  "%s": "%s"' "$sep" "$REPO/$f" "$dst"
        sep=","
      done
      printf '\n}}\n'
    } > "$WORK/overlay.json"
    echo "# overlay（修前测试文件）："
    sed 's/^/#   /' "$WORK/overlay.json"

    ( cd backend && heavy go test ./handlers -run "^(${TARGET_RE})$" -count=1 -v \
        -overlay "$WORK/overlay.json" ) > "$WORK/red.log" 2>&1
    RED_EXIT=$?
    grep -E '^ *--- (PASS|FAIL): ' "$WORK/red.log" | sed 's/^/# red: /'

    GATE_RED=0
    GATE_SIGNATURE_MISS=0
    for t in "${GATE_TESTS[@]}"; do
      segment "$WORK/red.log" "$t" "$WORK/seg-$t.txt"
      if grep -qE "^--- FAIL: ${t}( |$)" "$WORK/seg-$t.txt"; then
        # 门控类红样的唯一形态：handler 在落库前返回 403（#2964 门控）。
        if grep -qE 'actual *: *403' "$WORK/seg-$t.txt"; then
          GATE_RED=$((GATE_RED + 1))
        else
          GATE_SIGNATURE_MISS=$((GATE_SIGNATURE_MISS + 1))
          echo "# SIGNATURE_MISS: $t 的失败不是 403 门控形态" >&2
        fi
      fi
    done

    STALE_RED=0
    segment "$WORK/red.log" "$STALE_TEST" "$WORK/seg-$STALE_TEST.txt"
    if grep -qE 'expected: *40001' "$WORK/seg-$STALE_TEST.txt" \
       && grep -qE 'actual *: *40002' "$WORK/seg-$STALE_TEST.txt"; then
      STALE_RED=1
    fi

    RED_TOTAL_FAIL="$(int_or_zero "$(grep -cE '^--- FAIL: ' "$WORK/red.log")")"
    RED_UNEXPECTED_PASS=0
    for t in "${GATE_TESTS[@]}" "$STALE_TEST"; do
      if grep -qE "^--- PASS: ${t}( |$)" "$WORK/red.log"; then
        RED_UNEXPECTED_PASS=$((RED_UNEXPECTED_PASS + 1))
      fi
    done

    echo "# 门控类红样用例数：$GATE_RED（期望 8）"
    echo "# 陈旧断言红样用例数：$STALE_RED（期望 1）"
    echo "# 顶层失败数：$RED_TOTAL_FAIL（期望 9）"
    echo "# 修前意外通过的用例数：$RED_UNEXPECTED_PASS（期望 0）"
    echo "# 修前 -overlay 运行退出码：$RED_EXIT（期望非 0）"

    # 零用例守卫：-run 零匹配时 go test 仍可能 exit 0。
    # 红样按设计不含通过用例，守卫会报 ZERO_CASE_GUARD=FAIL —— 这是修前形态的
    # 预期结论；「用例真的跑了」由 TESTS_EXECUTED（>0）与 RED_TOTAL_FAIL=9 判定。
    gtg_verify_log "$WORK/red.log" "issue-$ISSUE-r0" | sed 's/^/# gtg: /' || true
    echo "# 说明：红样守卫 FAIL 属预期（无通过用例）；用例数见 TESTS_EXECUTED。"

    emit RED_GATE_40312_TESTS "$GATE_RED"
    emit RED_STALE_ASSERT_TESTS "$STALE_RED"
    emit RED_TOTAL_FAIL "$RED_TOTAL_FAIL"
    emit RED_UNEXPECTED_PASS "$RED_UNEXPECTED_PASS"
    ;;

  r1)
    test_db_env
    ( cd backend && heavy go test ./handlers -run "^(${TARGET_RE})$" -count=1 -v ) \
      > "$WORK/green.log" 2>&1
    TARGET_EXIT=$?
    grep -E '^ *--- (PASS|FAIL|SKIP): |^ok |^FAIL' "$WORK/green.log" | sed 's/^/# green: /'

    TARGET_TOP_PASS=0
    for t in "${GATE_TESTS[@]}" "$STALE_TEST"; do
      if grep -qE "^--- PASS: ${t}( |$)" "$WORK/green.log"; then
        TARGET_TOP_PASS=$((TARGET_TOP_PASS + 1))
      fi
    done
    GREEN_40312_HITS="$(int_or_zero "$(grep -c '40312' "$WORK/green.log")")"

    echo "# 修后顶层 PASS 用例数：$TARGET_TOP_PASS（期望 9）"
    echo "# 修后日志中 40312 命中：$GREEN_40312_HITS（期望 0）"
    echo "# 修后运行退出码：$TARGET_EXIT（期望 0）"

    if ! gtg_verify_log "$WORK/green.log" "issue-$ISSUE-r1" | sed 's/^/# gtg: /'; then
      echo "# ZERO_CASE_GUARD_FAILED: 本单用例未真正执行" >&2
      TARGET_EXIT=1
    fi

    emit TARGET_TOP_PASS "$TARGET_TOP_PASS"
    emit TARGET_EXIT "$TARGET_EXIT"
    emit GREEN_40312_HITS "$GREEN_40312_HITS"
    ;;

  r2)
    test_db_env
    ( cd backend && heavy go test ./handlers ./middleware -run "$NEIGHBOR_RE" -count=1 -v ) \
      > "$WORK/neighbor.log" 2>&1
    NEIGHBOR_EXIT=$?
    grep -E '^ *--- (PASS|FAIL|SKIP): |^ok |^FAIL' "$WORK/neighbor.log" | sed 's/^/# neighbor: /'

    NEIGHBOR_FAILS="$(int_or_zero "$(grep -cE '^ *--- FAIL: ' "$WORK/neighbor.log")")"
    NEIGHBOR_STAFF_GATE_PASS=0
    if grep -qE '^--- PASS: TestCreateOrderStaffGate2964( |$)' "$WORK/neighbor.log"; then
      NEIGHBOR_STAFF_GATE_PASS=1
    fi

    echo "# 邻居失败数：$NEIGHBOR_FAILS（期望 0）"
    echo "# 员工门控仍拒绝（TestCreateOrderStaffGate2964 PASS）：$NEIGHBOR_STAFF_GATE_PASS（期望 1）"

    if ! gtg_verify_log "$WORK/neighbor.log" "issue-$ISSUE-r2" | sed 's/^/# gtg: /'; then
      echo "# ZERO_CASE_GUARD_FAILED: 邻居用例未真正执行" >&2
      NEIGHBOR_EXIT=1
    fi

    emit NEIGHBOR_EXIT "$NEIGHBOR_EXIT"
    emit NEIGHBOR_FAILS "$NEIGHBOR_FAILS"
    emit NEIGHBOR_STAFF_GATE_PASS "$NEIGHBOR_STAFF_GATE_PASS"
    ;;

  r3)
    test_db_env
    # 纯上下文断言，不依赖数据库（TestMain 仍会连库，故沿用同一测试库环境）。
    ( cd backend && heavy go test ./testutil -run '^TestCustomerIdentityFixtures3126$' -count=1 -v ) \
      > "$WORK/guard.log" 2>&1
    GUARD_EXIT=$?
    sed 's/^/# guard: /' "$WORK/guard.log"

    GUARD_NOT_STAFF="$(int_or_zero "$(grep -cE 'GUARD_NOT_STAFF=1' "$WORK/guard.log")")"
    GUARD_STAFF_TRUE="$(int_or_zero "$(grep -cE 'GUARD_STAFF_TRUE=1' "$WORK/guard.log")")"
    GUARD_LEGACY_TRAP="$(int_or_zero "$(grep -cE 'GUARD_LEGACY_TRAP=1' "$WORK/guard.log")")"

    if ! gtg_verify_log "$WORK/guard.log" "issue-$ISSUE-r3" | sed 's/^/# gtg: /'; then
      echo "# ZERO_CASE_GUARD_FAILED: 夹具守卫未真正执行" >&2
      GUARD_EXIT=1
    fi

    emit GUARD_EXIT "$GUARD_EXIT"
    emit GUARD_NOT_STAFF "$GUARD_NOT_STAFF"
    emit GUARD_STAFF_TRUE "$GUARD_STAFF_TRUE"
    emit GUARD_LEGACY_TRAP "$GUARD_LEGACY_TRAP"
    ;;

  r4)
    test_db_env
    ( cd backend && heavy go build ./... ) > "$WORK/build.log" 2>&1
    BUILD_EXIT=$?
    echo "# go build ./...(backend) 尾部："
    tail -20 "$WORK/build.log" | sed 's/^/# build: /'

    # 编译冒烟：`-run '^$'` 只编译全包、不跑用例（P20 允许，非全量套件）。
    ( cd backend && heavy go test ./handlers ./testutil ./middleware -run '^$' -count=1 ) \
      > "$WORK/smoke.log" 2>&1
    COMPILE_SMOKE_EXIT=$?
    tail -20 "$WORK/smoke.log" | sed 's/^/# smoke: /'
    # `-run '^$'` 是纯编译冒烟（不执行任何用例），按 #2918 D4 对零用例守卫显式豁免；
    # 该豁免只由运行期包装器自动判定，本脚本走 heavy-run 子进程（GTG_DISABLE=1），
    # 因此这里显式声明豁免，不再对编译冒烟日志调用 gtg_verify_log。
    echo "# ZERO_CASE_GUARD: exempt (compile-smoke: -run '^$' only compiles packages)"

    emit BUILD_EXIT "$BUILD_EXIT"
    emit COMPILE_SMOKE_EXIT "$COMPILE_SMOKE_EXIT"
    ;;

  r5)
    test_db_env
    # ── (1) 修前红样：-overlay 只把 user_rental_1762_test.go 换回 FIX_REF^ 版本 ──
    PRE_DIR="$WORK/prefix1762"
    mkdir -p "$PRE_DIR"
    PRE_FILE="$PRE_DIR/$(basename "$T1762_FILE")"
    if ! git show "$RED_BASE_SHA:$T1762_FILE" > "$PRE_FILE" 2>/dev/null; then
      echo "ERROR: cannot read $T1762_FILE at RED_BASE_REF=$RED_BASE_REF" >&2
      exit 2
    fi
    printf '{"Replace": {"%s": "%s"}}\n' "$REPO/$T1762_FILE" "$PRE_FILE" > "$WORK/overlay1762.json"
    echo "# overlay（修前 $T1762_FILE）："
    sed 's/^/#   /' "$WORK/overlay1762.json"

    ( cd backend && heavy go test ./handlers -run "^(${T1762_RE})$" -count=1 -v \
        -overlay "$WORK/overlay1762.json" ) > "$WORK/red1762.log" 2>&1
    RED1762_EXIT=$?
    grep -E '^ *--- (PASS|FAIL): ' "$WORK/red1762.log" | sed 's/^/# red1762: /'

    RED_1762_403_TESTS=0
    RED_1762_SIGNATURE_MISS=0
    RED_1762_UNEXPECTED_PASS=0
    for t in "${T1762_TESTS[@]}"; do
      segment "$WORK/red1762.log" "$t" "$WORK/seg1762-$t.txt"
      if grep -qE "^--- FAIL: ${t}( |$)" "$WORK/seg1762-$t.txt"; then
        # 该文件只断言 201：门控红样的形态是 `expected: 201` / `actual  : 403`，
        # 日志里**没有** 40312 字样（计划 D12），因此信号取 201/403 对。
        if grep -qE 'expected: *201' "$WORK/seg1762-$t.txt" \
           && grep -qE 'actual *: *403' "$WORK/seg1762-$t.txt"; then
          RED_1762_403_TESTS=$((RED_1762_403_TESTS + 1))
        else
          RED_1762_SIGNATURE_MISS=$((RED_1762_SIGNATURE_MISS + 1))
          echo "# SIGNATURE_MISS: $t 的失败不是 expected 201 / actual 403 门控形态" >&2
        fi
      elif grep -qE "^--- PASS: ${t}( |$)" "$WORK/seg1762-$t.txt"; then
        RED_1762_UNEXPECTED_PASS=$((RED_1762_UNEXPECTED_PASS + 1))
      fi
    done

    echo "# 修前 403 红样用例数：$RED_1762_403_TESTS（期望 3）"
    echo "# 修前失败形态不匹配数：$RED_1762_SIGNATURE_MISS（期望 0）"
    echo "# 修前意外通过的用例数：$RED_1762_UNEXPECTED_PASS（期望 0）"
    echo "# 修前 -overlay 运行退出码：$RED1762_EXIT（期望非 0）"

    # 红样按设计不含通过用例，gtg 守卫会报 FAIL —— 属预期；「用例真的跑了」
    # 由 RED_1762_403_TESTS=3 与 SIGNATURE_MISS=0 判定。
    gtg_verify_log "$WORK/red1762.log" "issue-$ISSUE-r5-red" | sed 's/^/# gtg: /' || true
    echo "# 说明：红样守卫 FAIL 属预期（无通过用例）；用例数见顶部 gtg TESTS_EXECUTED。"

    # ── (2) 修后：当前源码跑同 3 例 ─────────────────────────────────────────
    ( cd backend && heavy go test ./handlers -run "^(${T1762_RE})$" -count=1 -v ) \
      > "$WORK/green1762.log" 2>&1
    TARGET_1762_EXIT=$?
    grep -E '^ *--- (PASS|FAIL|SKIP): |^ok |^FAIL' "$WORK/green1762.log" | sed 's/^/# green1762: /'

    TARGET_1762_PASS=0
    for t in "${T1762_TESTS[@]}"; do
      if grep -qE "^--- PASS: ${t}( |$)" "$WORK/green1762.log"; then
        TARGET_1762_PASS=$((TARGET_1762_PASS + 1))
      fi
    done
    GREEN_40312_HITS="$(int_or_zero "$(grep -c '40312' "$WORK/green1762.log")")"
    echo "# 修后顶层 PASS 用例数：$TARGET_1762_PASS（期望 3）"
    echo "# 修后日志中 40312 命中：$GREEN_40312_HITS（期望 0）"
    echo "# 修后运行退出码：$TARGET_1762_EXIT（期望 0）"

    if ! gtg_verify_log "$WORK/green1762.log" "issue-$ISSUE-r5" | sed 's/^/# gtg: /'; then
      echo "# ZERO_CASE_GUARD_FAILED: R5 修后用例未真正执行" >&2
      TARGET_1762_PASS=0
    fi
    if [ "$TARGET_1762_EXIT" != "0" ] && [ "$TARGET_1762_PASS" = "3" ]; then
      echo "# 退出码非 0 但 3 例均 PASS（疑似包内其他失败）——按失败处理" >&2
      TARGET_1762_PASS=2
    fi

    emit RED_1762_403_TESTS "$RED_1762_403_TESTS"
    emit RED_1762_UNEXPECTED_PASS "$RED_1762_UNEXPECTED_PASS"
    emit TARGET_1762_PASS "$TARGET_1762_PASS"
    emit GREEN_40312_HITS "$GREEN_40312_HITS"
    ;;

  r6)
    test_db_env
    # 族级清扫：handlers 包内全部 `TestCreateOrder*` / `TestBatchCreateOrder*`。
    # `-run` 在命令里（P20 边界），不跑全量套件。
    ( cd backend && heavy go test ./handlers -run "$FAMILY_RE" -count=1 -v ) \
      > "$WORK/family.log" 2>&1
    FAMILY_EXIT=$?
    grep -E '^ *--- (PASS|FAIL|SKIP): |^ok |^FAIL' "$WORK/family.log" | sed 's/^/# family: /'

    FAMILY_FAILS="$(int_or_zero "$(grep -cE '^ *--- FAIL: ' "$WORK/family.log")")"
    FAMILY_TESTS_EXECUTED="$(gtg_tests_executed "$WORK/family.log")"
    FAMILY_PASSED="$(gtg_tests_passed "$WORK/family.log")"

    if [ "$FAMILY_FAILS" != "0" ]; then
      echo "# 残留失败（必须为 0；本单不允许留红，逐条需归属 Issue）："
      grep -E '^ *--- FAIL: ' "$WORK/family.log" \
        | sed 's/^ *--- FAIL: /FAIL:/' | sed 's/^/#   /'
    fi
    echo "# 族级失败数：$FAMILY_FAILS（期望 0）"
    echo "# 族级执行用例数：$FAMILY_TESTS_EXECUTED（期望 ≥ 1）"
    echo "# 族级通过用例数：$FAMILY_PASSED"
    echo "# 族级运行退出码：$FAMILY_EXIT（期望 0）"

    if ! gtg_verify_log "$WORK/family.log" "issue-$ISSUE-r6" | sed 's/^/# gtg: /'; then
      echo "# ZERO_CASE_GUARD_FAILED: 族级清扫未真正执行" >&2
      [ "$FAMILY_FAILS" = "0" ] && FAMILY_FAILS=1
    fi
    if [ "$FAMILY_EXIT" != "0" ] && [ "$FAMILY_FAILS" = "0" ]; then
      echo "# 退出码非 0 但无顶层 FAIL 行（疑似 panic / 构建失败）——按失败处理" >&2
      FAMILY_FAILS=1
    fi
    if [ "$FAMILY_TESTS_EXECUTED" -le 0 ]; then
      echo "# 族级选择器零匹配（死选择器）——按失败处理" >&2
      FAMILY_FAILS=1
    fi

    emit FAMILY_FAILS "$FAMILY_FAILS"
    emit FAMILY_TESTS_EXECUTED "$FAMILY_TESTS_EXECUTED"
    ;;

  r7)
    # 四源一致（plan-source）：计划评论 / plan.md / gate 报告 / evidence.json
    # 的 plan_sha256 必须相等（Rev 2 / D14）。仓库内自足，不依赖
    # ~/.config/opencode（同 verify-2479.sh / verify-2484.sh 范式）。
    PLAN_FILE="docs/evidence/$ISSUE/plan.md"
    GATE_FILE="docs/evidence/$ISSUE/pre-ready-$ISSUE.json"
    EV_FILE="docs/evidence/$ISSUE/evidence.json"

    COMMENT_SHA="$(gh issue view "$ISSUE" --json comments \
      -q '[.comments[]|select(.body|startswith("## Accepted Plan"))]|last|.body' 2>/dev/null \
      | sha256sum | awk '{print $1}')"
    PLAN_SHA="$(sha256sum "$PLAN_FILE" 2>/dev/null | awk '{print $1}')"
    GATE_SHA="$(jq -r '.plan_sha256 // empty' "$GATE_FILE" 2>/dev/null || true)"
    EV_SHA="$(jq -r '.gate.plan_sha256 // .plan_sha256 // empty' "$EV_FILE" 2>/dev/null || true)"

    printf 'COMMENT_SHA=%s\n' "${COMMENT_SHA:-<empty>}"
    printf 'PLAN_SHA=%s\n' "${PLAN_SHA:-<empty>}"
    printf 'GATE_SHA=%s\n' "${GATE_SHA:-<empty>}"
    printf 'EV_SHA=%s\n' "${EV_SHA:-<empty>}"

    PLAN_SOURCE_MISSING=0
    for v in "$COMMENT_SHA" "$PLAN_SHA" "$GATE_SHA" "$EV_SHA"; do
      [ -n "$v" ] || PLAN_SOURCE_MISSING=$((PLAN_SOURCE_MISSING + 1))
    done
    if [ "$PLAN_SOURCE_MISSING" = "0" ]; then
      for pair in "plan.md:$PLAN_SHA" "gate:$GATE_SHA" "evidence.json:$EV_SHA"; do
        src="${pair%%:*}"
        val="${pair#*:}"
        if [ "$val" != "$COMMENT_SHA" ]; then
          echo "# MISMATCH: $src 的 plan_sha256 与计划评论不一致（$val != $COMMENT_SHA）" >&2
          PLAN_SOURCE_MISSING=$((PLAN_SOURCE_MISSING + 1))
        fi
      done
    fi
    PLAN_SOURCE_OK=0
    [ "$PLAN_SOURCE_MISSING" = "0" ] && PLAN_SOURCE_OK=1

    echo "# 缺失/不一致的源个数：$PLAN_SOURCE_MISSING（期望 0）"
    if [ "$PLAN_SOURCE_OK" = "1" ]; then
      echo "# 四源 plan_sha256 一致：PASS"
    else
      echo "# 四源 plan_sha256 不一致/缺失：FAIL（先刷新 plan.md、重跑 gate、再写 evidence.json 的 plan_sha256）"
    fi

    emit PLAN_SOURCE_OK "$PLAN_SOURCE_OK"
    emit PLAN_SOURCE_MISSING "$PLAN_SOURCE_MISSING"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
