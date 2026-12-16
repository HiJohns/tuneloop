#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3089.sh — evidence runner for #3089
#   P2-B1 顾客可见英文 message：user 家族（`userOptionalAuth` 顾客可达分支的
#   4 个 L1 键中文收口；staff/admin 分支保持英文）。
#
# 用法：bash scripts/verify-3089.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3089/R1-scan.txt
#       修前/修后 ASCII 站点计数 + 扫描器闸：
#       BEFORE_BATCH_UNIQUE / BEFORE_BATCH_OCC / BEFORE_CUSTOMER_SITES /
#       AFTER_BATCH_UNIQUE / AFTER_BATCH_OCC / AFTER_CUSTOMER_SITES /
#       OUT_OF_SCOPE_SITES / NEW_ASCII / SCAN_CHECK_EXIT
#   r2  docs/evidence/3089/R2-diff.txt
#       契约不变（只改 `"message"` 字面量）：PRODUCT_GO_FILES_CHANGED /
#       MESSAGE_LINES_CHANGED / NON_MESSAGE_LINES_CHANGED
#   r3  docs/evidence/3089/R3-tests-build.txt
#       编译 + 定向回归 + 2 条新断言：BUILD_EXIT / COMPILE_SMOKE_EXIT /
#       GO_TEST_EXIT / TEST_FAIL_LINES / MESSAGE_SUBTESTS
#   r4  docs/evidence/3089/R4-baseline-map.txt
#       基线 scoped 变更 + L1 映射不动点 + 范围文档不扩围：
#       BASELINE_ROWS_BEFORE / BASELINE_ADDED_ROWS / BASELINE_REMOVED_ROWS /
#       BASELINE_DECREMENTED_ROWS / BASELINE_UNRELATED_ROWS_CHANGED /
#       BASELINE_ROWS_AFTER / SCAN_REMOVED /
#       L1_KEYS_PC / L1_KEYS_MOBILE / L1_VALUES_MATCH_LITERALS /
#       SCOPE_DOC_NOTE_ADDED / SCOPE_DOC_FROZEN_ROWS_CHANGED
#       （Rev 2：唯一不变量 AFTER = BEFORE − REMOVED_ROWS；SCAN_REMOVED 钉死
#       「基线 = 当前发射集合」）
#   r5  docs/evidence/3089/R5-doc-parity.txt
#       端点示例平价闸：DOC_PARITY_USER_EXIT / DOC_PARITY_USER_VIOLATION /
#       DOC_PARITY_USER_MATCH / DOC_EXAMPLE_LINES_CHANGED
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 逐行对账计划 `## Evidence Contract`）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只负责计算取值，
#     不手抄常量（`emit` 只做形态校验）。
#   * `verify_lib_finish` 对账**全部** 5 行合同，因此首轮中间态 `RESULT: FAIL`
#     属预期（兄弟产物未落盘）；5 份产物齐备后再跑一遍即全绿。
#   * r3 只用一次性测试库（127.0.0.1:15433 / tuneloop_test_3089），不碰开发库。
#   * 修前快照一律取**第一个** fix 提交的父提交（`<first-fix>^`），不依赖工作树历史。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）；
#     不跑全量 `go test ./...`（P20），全量由 Gate-Board #2450 波次承担。
#   * 产物由脚本自身写盘（不是靠调用方重定向），避免旧产物冒充新证据。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="2cc2e03b2ced36f14c429ff6f9856ddfe765de60"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="2cc2e03b2ced36f14c429ff6f9856ddfe765de60"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,43p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3089
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

case "$MODE" in
  r1) ARTIFACT="$OUT_DIR/R1-scan.txt" ;;
  r2) ARTIFACT="$OUT_DIR/R2-diff.txt" ;;
  r3) ARTIFACT="$OUT_DIR/R3-tests-build.txt" ;;
  r4) ARTIFACT="$OUT_DIR/R4-baseline-map.txt" ;;
  r5) ARTIFACT="$OUT_DIR/R5-doc-parity.txt" ;;
esac

# 零用例守卫（#2852/#2918）：GTG_DISABLE 只关闭运行期 `go()` 包装器（重命令走
# heavy-run 子进程）；「这次到底跑了几个用例」仍由显式的 `gtg_verify_log` 判定。
GTG_DISABLE=1
# shellcheck disable=SC1091
. "$REPO/scripts/go-test-guard.sh"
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

# 修前基准 = 第一个 fix(issue-3089) 提交的父提交（计划 G0 的 `<first-fix>^`）。
FIX_FIRST="${FIX_FIRST:-$FIX_FIRST_PIN}"
if [ -z "$FIX_FIRST" ]; then
  echo "ERROR: no fix(issue-$ISSUE) commit found; run r1..r5 after the fix commit lands" >&2
  exit 2
fi
export FIX_REF="${FIX_REF:-$FIX_FIRST}"
PRE_BASE="$(git rev-parse "$FIX_FIRST^")"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

RENTAL="backend/handlers/user_rental.go"
ONBOARDING="backend/handlers/user_onboarding.go"
SETTLEMENT="backend/handlers/user_settlement.go"
POINTS="backend/handlers/user_points.go"
BATCH_FILES=("$RENTAL" "$ONBOARDING" "$SETTLEMENT" "$POINTS")
BASELINE="docs/ops/ascii-message-baseline.txt"
SCOPE_DOC="docs/ops/ascii-message-scope.md"
API_DOC="docs/spec/api/api.md"
PC="frontend-pc/src/services/errorMessages.js"
MOBILE="frontend-mobile/src/services/errorMessages.js"

# 顾客可达（`userOptionalAuth`）函数：本单必须归零（D2）。
CUSTOMER_FUNCS=(CreateOrder BatchCreateOrder CalculateRental GetOnboardingStatus
                GetIdPhotos DeleteIdPhoto GetBalance ListTransactions
                CalculateSettlement ConfirmSettlement)
# staff/admin（`authRequired` / `userRequired`）函数：本单不得改动（D2 负例钉死）。
OUT_OF_SCOPE_FUNCS=(GetUserIdPhotos AdminUploadIDPhoto AdminDeleteIdPhoto StaffRefundOrder)
# 本单 4 个目标键（逐字等于两端 L1 中文值，D1）。
TARGET_KEYS=("user not found" "user sync failed" "failed to query pricing config" "order not found")

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }
int_or_zero() { case "${1:-}" in ''|*[!0-9]*) printf '0' ;; *) printf '%s' "$1" ;; esac; }
uniq_count() { sort -u | wc -l | tr -d ' '; }
occ_count() { wc -l | tr -d ' '; }
ascii_only() { LC_ALL=C grep -P '^[\x00-\x7F]*$' || true; }

# 与 scripts/scan-ascii-messages.sh 的字面量口径对齐：
#   `"message": "<literal>"`，且整串不含 CJK（CJK = U+4E00..U+9FFF）。
# 表达式形态（`err.Error()` 等）不在本单范围（表达式基线 #2866 冻结）。
message_literals() { # <file> [func]
  local file="$1" fn="${2:-}"
  if [ -n "$fn" ]; then
    awk -v fn="$fn" '
      /^func / {
        if ($0 ~ "^func (\\([^)]*\\) )?" fn "\\(") inside = 1; else inside = 0
        next
      }
      inside { print }
    ' "$file"
  else
    cat "$file"
  fi | grep -oE '"message": *"[^"]*"' 2>/dev/null \
      | sed -E 's/^"message": *"//; s/"$//' \
      | ascii_only || true
}

target_key_occ() { # <file> [func] -> occurrences of the 4 target keys
  local file="$1" fn="${2:-}" key n total=0
  for key in "${TARGET_KEYS[@]}"; do
    n="$(message_literals "$file" "$fn" | grep -cxF "$key" || true)"
    total=$((total + $(int_or_zero "$n")))
  done
  printf '%s\n' "$total"
}

# 一次性 PG（127.0.0.1:15433）；TestMain 会克隆模板库，不碰开发库。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3089}"
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3089}"
  # 构建临时目录/缓存放 $HOME（worktree 位于 tmpfs，配额外溢会让编译假红；
  # 同族先例 scripts/verify-3090.sh 亦用 $HOME/.cache/ocbuild-<issue>）。
  export TMPDIR="${TMPDIR:-$HOME/.cache/ocbuild-$ISSUE/tmp}"
  export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-$ISSUE/gocache}"
  mkdir -p "$TMPDIR" "$GOCACHE"
}

run() {
  verify_lib_provenance "$ISSUE" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  printf 'FIX_REF=%s\n' "$(git rev-parse "$FIX_REF")"
  printf 'PRE_BASE=%s\n' "$PRE_BASE"

  case "$MODE" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
  esac

  # 末行 RESULT 由 verify_lib_finish 对账计划 ## Evidence Contract 后输出。
  verify_lib_finish "$ISSUE"
}

# ------------------------------------------------------------------ r1
row_r1() {
  local f
  : > "$WORK/pre.all"
  for f in "${BATCH_FILES[@]}"; do
    git show "$PRE_BASE:$f" > "$WORK/pre-$(basename "$f")" || exit 2
    cat "$WORK/pre-$(basename "$f")" >> "$WORK/pre.all"
  done

  # §0.B 的口径是「逐文件 unique」，合计 = 各文件 unique 之和（不是全局去重）。
  BEFORE_BATCH_UNIQUE=0
  for f in "${BATCH_FILES[@]}"; do
    n="$(message_literals "$WORK/pre-$(basename "$f")" | uniq_count)"
    n="$(int_or_zero "$n")"
    echo "# 修前 $(basename "$f") unique/occ = $n/$(message_literals "$WORK/pre-$(basename "$f")" | occ_count)"
    BEFORE_BATCH_UNIQUE=$((BEFORE_BATCH_UNIQUE + n))
  done
  BEFORE_BATCH_OCC="$(message_literals "$WORK/pre.all" | occ_count)"

  BEFORE_CUSTOMER_SITES=0
  for fn in "${CUSTOMER_FUNCS[@]}"; do
    for f in "${BATCH_FILES[@]}"; do
      n="$(target_key_occ "$WORK/pre-$(basename "$f")" "$fn")"
      BEFORE_CUSTOMER_SITES=$((BEFORE_CUSTOMER_SITES + n))
    done
  done

  AFTER_BATCH_UNIQUE=0
  for f in "${BATCH_FILES[@]}"; do
    n="$(message_literals "$f" | uniq_count)"
    n="$(int_or_zero "$n")"
    echo "# 修后 $(basename "$f") unique/occ = $n/$(message_literals "$f" | occ_count)"
    AFTER_BATCH_UNIQUE=$((AFTER_BATCH_UNIQUE + n))
  done
  AFTER_BATCH_OCC="$(for f in "${BATCH_FILES[@]}"; do message_literals "$f"; done | occ_count)"

  AFTER_CUSTOMER_SITES=0
  for fn in "${CUSTOMER_FUNCS[@]}"; do
    for f in "${BATCH_FILES[@]}"; do
      n="$(target_key_occ "$f" "$fn")"
      AFTER_CUSTOMER_SITES=$((AFTER_CUSTOMER_SITES + n))
    done
  done

  # G0 derived value：文件内 ASCII 站点 − 顾客可达站点（修后树）。
  OUT_OF_SCOPE_SITES=$((AFTER_BATCH_OCC - AFTER_CUSTOMER_SITES))
  printf '# staff/admin（不得改动）逐函数 ASCII 站点数（合计应=%s）：\n' "$OUT_OF_SCOPE_SITES"
  for fn in "${OUT_OF_SCOPE_FUNCS[@]}"; do
    for f in "${BATCH_FILES[@]}"; do
      n="$(message_literals "$f" "$fn" | occ_count)"
      [ "$n" = "0" ] || echo "#   $fn @ $(basename "$f") = $n"
    done
  done

  bash scripts/scan-ascii-messages.sh --check > "$WORK/check.log" 2>&1
  SCAN_CHECK_EXIT=$?
  sed 's/^/# scan: /' "$WORK/check.log"
  NEW_ASCII="$(int_or_zero "$(sed -n 's/^NEW_ASCII=//p' "$WORK/check.log")")"

  echo "# 修前 4 文件命中键（$PRE_BASE）："
  message_literals "$WORK/pre.all" | sort | uniq -c | sed 's/^/#   /'
  echo "# 修后 4 文件残留键（应只剩 3 unique / 6 occ 的 staff 分支）："
  for f in "${BATCH_FILES[@]}"; do message_literals "$f"; done | sort | uniq -c | sed 's/^/#   /'

  emit BEFORE_BATCH_UNIQUE "$(int_or_zero "$BEFORE_BATCH_UNIQUE")"
  emit BEFORE_BATCH_OCC "$(int_or_zero "$BEFORE_BATCH_OCC")"
  emit BEFORE_CUSTOMER_SITES "$(int_or_zero "$BEFORE_CUSTOMER_SITES")"
  emit AFTER_BATCH_UNIQUE "$(int_or_zero "$AFTER_BATCH_UNIQUE")"
  emit AFTER_BATCH_OCC "$(int_or_zero "$AFTER_BATCH_OCC")"
  emit AFTER_CUSTOMER_SITES "$(int_or_zero "$AFTER_CUSTOMER_SITES")"
  emit OUT_OF_SCOPE_SITES "$(int_or_zero "$OUT_OF_SCOPE_SITES")"
  emit NEW_ASCII "$NEW_ASCII"
  emit SCAN_CHECK_EXIT "$SCAN_CHECK_EXIT"
}

# ------------------------------------------------------------------ r2
row_r2() {
  # 产品文件 = 本单 fix 起（含证据）变更集中，排除证据/文档、测试与证据执行器。
  mapfile -t product < <(
    git diff --name-only "$PRE_BASE" HEAD \
      | grep -vE '^docs/' \
      | grep -vE '^tmp/' \
      | grep -vE '_test\.go$' \
      | grep -vE "^scripts/verify-$ISSUE\.sh$" \
      || true
  )
  PRODUCT_GO_FILES_CHANGED="${#product[@]}"
  echo "# 产品文件：${product[*]:-<none>}"

  : > "$WORK/product.diff"
  if [ "$PRODUCT_GO_FILES_CHANGED" -gt 0 ]; then
    git diff "$PRE_BASE" HEAD -- "${product[@]}" > "$WORK/product.diff"
  fi

  # 只看内容行（排除 +++/--- 头）。
  grep -E '^[+-]' "$WORK/product.diff" | grep -vE '^(\+\+\+|---)' > "$WORK/changed.lines" || true
  MESSAGE_LINES_CHANGED="$(grep -c '"message":' "$WORK/changed.lines" || true)"
  MESSAGE_LINES_CHANGED="$(int_or_zero "$MESSAGE_LINES_CHANGED")"
  NON_MESSAGE_LINES_CHANGED="$(grep -vc '"message":' "$WORK/changed.lines" || true)"
  NON_MESSAGE_LINES_CHANGED="$(int_or_zero "$NON_MESSAGE_LINES_CHANGED")"

  echo "# 变更内容行（$PRE_BASE..HEAD，产品文件）："
  sed 's/^/#   /' "$WORK/changed.lines"

  emit PRODUCT_GO_FILES_CHANGED "$PRODUCT_GO_FILES_CHANGED"
  emit MESSAGE_LINES_CHANGED "$MESSAGE_LINES_CHANGED"
  emit NON_MESSAGE_LINES_CHANGED "$NON_MESSAGE_LINES_CHANGED"
}

# ------------------------------------------------------------------ r3
row_r3() {
  test_db_env

  ( cd backend && heavy go build ./... ) > "$WORK/build.log" 2>&1
  BUILD_EXIT=$?
  tail -20 "$WORK/build.log" | sed 's/^/# build: /'

  # 编译冒烟：`-run '^$'` 只编译全包、不跑用例（P20 允许，非全量套件）。
  ( cd backend && heavy go test ./handlers -run '^$' -count=1 ) > "$WORK/smoke.log" 2>&1
  COMPILE_SMOKE_EXIT=$?
  tail -20 "$WORK/smoke.log" | sed 's/^/# smoke: /'

  # 定向用例：本单新增的 2 条 message 断言（§2 N1/N2）。
  TARGETED_RUN='^(TestUserMessages3089_BalanceUserNotFound|TestUserMessages3089_SettlementOrderNotFound)$'
  ( cd backend && heavy go test ./handlers -run "$TARGETED_RUN" -count=1 -v ) > "$WORK/test.log" 2>&1
  GO_TEST_EXIT=$?
  grep -E '^ *--- (PASS|FAIL|SKIP): |^ok |^FAIL|^PASS' "$WORK/test.log" | sed 's/^/# test: /'

  if ! gtg_verify_log "$WORK/test.log" "issue-$ISSUE-r3" | sed 's/^/# gtg: /'; then
    echo "# ZERO_CASE_GUARD_FAILED: 本单定向用例未真正执行" >&2
    GO_TEST_EXIT=1
  fi

  # 红样本（仅注释行，不进 token 集）：用 `go test -overlay` 把两个 handler 换回
  # 修前版本，同一组断言必须失败——证明断言对「仍是英文」敏感，而不是恒真。
  git show "$PRE_BASE:$SETTLEMENT" > "$WORK/neg-settlement.go" || exit 2
  git show "$PRE_BASE:$POINTS" > "$WORK/neg-points.go" || exit 2
  python3 - "$REPO/$SETTLEMENT" "$WORK/neg-settlement.go" \
            "$REPO/$POINTS" "$WORK/neg-points.go" > "$WORK/overlay.json" <<'PY'
import json
import sys
print(json.dumps({"Replace": {sys.argv[1]: sys.argv[2], sys.argv[3]: sys.argv[4]}}))
PY
  ( cd backend && heavy go test ./handlers -run "$TARGETED_RUN" -count=1 \
      -overlay "$WORK/overlay.json" ) > "$WORK/neg.log" 2>&1
  NEG_RED_EXIT=$?
  NEG_RED_FAILED="$(grep -cE '^ *--- FAIL: TestUserMessages3089_' "$WORK/neg.log" || true)"
  NEG_RED_FAILED="$(int_or_zero "$NEG_RED_FAILED")"
  echo "# neg-red: exit=$NEG_RED_EXIT failed=$NEG_RED_FAILED（overlay 回退 $SETTLEMENT + $POINTS，期望 exit≠0 且 failed=2）"
  grep -E '^ *--- (PASS|FAIL): TestUserMessages3089_' "$WORK/neg.log" | sed 's/^/# neg-red: /'
  [ "$NEG_RED_EXIT" -ne 0 ] && [ "$NEG_RED_FAILED" -eq 2 ] || {
    echo "# NEG_RED_SAMPLE_UNEXPECTED: 红样本未按预期失败（断言可能恒真）" >&2
    GO_TEST_EXIT=1
  }

  TEST_FAIL_LINES="$(grep -cE '^ *--- FAIL: ' "$WORK/test.log" || true)"
  TEST_FAIL_LINES="$(int_or_zero "$TEST_FAIL_LINES")"
  MESSAGE_SUBTESTS="$(grep -cE '^ *--- PASS: TestUserMessages3089_' "$WORK/test.log" || true)"
  MESSAGE_SUBTESTS="$(int_or_zero "$MESSAGE_SUBTESTS")"

  emit BUILD_EXIT "$BUILD_EXIT"
  emit COMPILE_SMOKE_EXIT "$COMPILE_SMOKE_EXIT"
  emit GO_TEST_EXIT "$GO_TEST_EXIT"
  emit TEST_FAIL_LINES "$TEST_FAIL_LINES"
  emit MESSAGE_SUBTESTS "$MESSAGE_SUBTESTS"
}

# ------------------------------------------------------------------ r4
row_r4() {
  git show "$PRE_BASE:$BASELINE" > "$WORK/pre-baseline.txt" || exit 2
  BASELINE_ROWS_BEFORE="$(grep -vc '^#' "$WORK/pre-baseline.txt" | tr -d ' ')"
  BASELINE_ROWS_BEFORE="$(int_or_zero "$BASELINE_ROWS_BEFORE")"

  # 行键 = file<TAB>message（第 3 列计数单独比对）。
  grep -v '^#' "$WORK/pre-baseline.txt" | cut -f1,2 | sort -u > "$WORK/pre.keys"
  grep -v '^#' "$BASELINE" | cut -f1,2 | sort -u > "$WORK/post.keys"
  BASELINE_ADDED_ROWS="$(comm -13 "$WORK/pre.keys" "$WORK/post.keys" | uniq_count)"
  BASELINE_REMOVED_ROWS="$(comm -23 "$WORK/pre.keys" "$WORK/post.keys" | uniq_count)"
  BASELINE_ADDED_ROWS="$(int_or_zero "$BASELINE_ADDED_ROWS")"
  BASELINE_REMOVED_ROWS="$(int_or_zero "$BASELINE_REMOVED_ROWS")"
  echo "# 基线新增行（应为空）："
  comm -13 "$WORK/pre.keys" "$WORK/post.keys" | sed 's/^/#   /'
  echo "# 基线删除行（应为 4：rental×2 + points×1 + settlement「user sync failed」×1）："
  comm -23 "$WORK/pre.keys" "$WORK/post.keys" | sed 's/^/#   /'

  # 同键计数下降的行数。
  BASELINE_DECREMENTED_ROWS=0
  while IFS=$'\t' read -r kf km; do
    [ -n "${kf:-}" ] || continue
    pre_c="$(awk -F'\t' -v f="$kf" -v m="$km" '$1 == f && $2 == m { print $3 }' "$WORK/pre-baseline.txt")"
    post_c="$(awk -F'\t' -v f="$kf" -v m="$km" '$1 == f && $2 == m { print $3 }' "$BASELINE")"
    [ -n "$post_c" ] || continue
    if [ "${post_c:-0}" -lt "${pre_c:-0}" ]; then
      BASELINE_DECREMENTED_ROWS=$((BASELINE_DECREMENTED_ROWS + 1))
      echo "#   计数下降：$kf → $km：$pre_c → $post_c"
    fi
  done < "$WORK/post.keys"

  # 非本单 4 文件的基线行（含计数）必须零改动 → scoped 编辑的反向钉子。
  # 用 pattern 文件一次过滤（逐文件追加会重复计数，comm -3 会成倍放大）。
  : > "$WORK/batch.patterns"
  for f in "${BATCH_FILES[@]}"; do printf '%s\t\n' "$f" >> "$WORK/batch.patterns"; done
  grep -v '^#' "$WORK/pre-baseline.txt" | grep -vF -f "$WORK/batch.patterns" > "$WORK/pre.other" || true
  grep -v '^#' "$BASELINE" | grep -vF -f "$WORK/batch.patterns" > "$WORK/post.other" || true
  sort -o "$WORK/pre.other" "$WORK/pre.other"
  sort -o "$WORK/post.other" "$WORK/post.other"
  BASELINE_UNRELATED_ROWS_CHANGED="$(comm -3 "$WORK/pre.other" "$WORK/post.other" | wc -l | tr -d ' ')"
  BASELINE_UNRELATED_ROWS_CHANGED="$(int_or_zero "$BASELINE_UNRELATED_ROWS_CHANGED")"
  BASELINE_ROWS_AFTER="$(grep -vc '^#' "$BASELINE" | tr -d ' ')"
  BASELINE_ROWS_AFTER="$(int_or_zero "$BASELINE_ROWS_AFTER")"

  # 扫描器 --report 的 REMOVED：基线中已消失、但代码里也不再发射的键数。
  # 「基线 = 当前发射集合」成立时必为 0（Rev 2 负例：只删 3 行 → REMOVED=1）。
  bash scripts/scan-ascii-messages.sh --report > "$WORK/scan.log" 2>&1
  SCAN_REPORT_EXIT=$?
  sed 's/^/# scan: /' "$WORK/scan.log"
  SCAN_REMOVED="$(int_or_zero "$(sed -n 's/^REMOVED=//p' "$WORK/scan.log")")"
  echo "# scan --report 退出码 = $SCAN_REPORT_EXIT"

  echo "# 修后基线中本单 4 文件的行："
  for f in "${BATCH_FILES[@]}"; do grep -F "$f	" "$BASELINE" || true; done | sed 's/^/#   /'

  # L1 映射不动点：4 个键在两端仍存在，且中文化与新字面量逐字相等（顾客可见文本零变化）。
  local l1
  l1="$(python3 - "$PC" "$MOBILE" "$RENTAL" "$ONBOARDING" "$SETTLEMENT" "$POINTS" <<'PY'
import re, sys

pc_path, mobile_path = sys.argv[1], sys.argv[2]
product_paths = sys.argv[3:]
KEYS = ["user not found", "user sync failed", "failed to query pricing config", "order not found"]

def load_map(path):
    text = open(path, encoding="utf-8").read()
    return dict(re.findall(r"'([^']+)'\s*:\s*'([^']*)'", text))

pc, mobile = load_map(pc_path), load_map(mobile_path)
literals = set()
for p in product_paths:
    literals |= set(re.findall(r'"message":\s*"([^"]*)"', open(p, encoding="utf-8").read()))

pc_keys = sum(1 for k in KEYS if k in pc)
mobile_keys = sum(1 for k in KEYS if k in mobile)
matched = sum(1 for k in KEYS
              if k in pc and k in mobile and pc[k] == mobile[k] and pc[k] in literals)

for k in KEYS:
    print("# L1[%s] pc=%r mobile=%r literal_present=%s"
          % (k, pc.get(k), mobile.get(k), (pc.get(k) in literals)))
print("L1_KEYS_PC=%d" % pc_keys)
print("L1_KEYS_MOBILE=%d" % mobile_keys)
print("L1_VALUES_MATCH_LITERALS=%d" % matched)
PY
)"
  printf '%s\n' "$l1" | sed 's/^\([A-Z]\)/# \1/; t; p; d'
  L1_KEYS_PC="$(printf '%s\n' "$l1" | sed -n 's/^L1_KEYS_PC=//p')"
  L1_KEYS_MOBILE="$(printf '%s\n' "$l1" | sed -n 's/^L1_KEYS_MOBILE=//p')"
  L1_VALUES_MATCH_LITERALS="$(printf '%s\n' "$l1" | sed -n 's/^L1_VALUES_MATCH_LITERALS=//p')"

  # 范围文档：只允许新增 1 段（#3089 登记），冻结表数字零改动。
  git show "$PRE_BASE:$SCOPE_DOC" > "$WORK/pre-scope.md" || exit 2
  SCOPE_DOC_NOTE_ADDED="$(grep -c '^> \*\*#3089' "$SCOPE_DOC" || true)"
  SCOPE_DOC_NOTE_ADDED="$(int_or_zero "$SCOPE_DOC_NOTE_ADDED")"
  grep '^|' "$WORK/pre-scope.md" | sort > "$WORK/pre-scope.rows" || true
  grep '^|' "$SCOPE_DOC" | sort > "$WORK/post-scope.rows" || true
  SCOPE_DOC_FROZEN_ROWS_CHANGED="$(comm -3 "$WORK/pre-scope.rows" "$WORK/post-scope.rows" | wc -l | tr -d ' ')"
  SCOPE_DOC_FROZEN_ROWS_CHANGED="$(int_or_zero "$SCOPE_DOC_FROZEN_ROWS_CHANGED")"

  emit BASELINE_ROWS_BEFORE "$BASELINE_ROWS_BEFORE"
  emit BASELINE_ADDED_ROWS "$BASELINE_ADDED_ROWS"
  emit BASELINE_REMOVED_ROWS "$BASELINE_REMOVED_ROWS"
  emit BASELINE_DECREMENTED_ROWS "$(int_or_zero "$BASELINE_DECREMENTED_ROWS")"
  emit BASELINE_UNRELATED_ROWS_CHANGED "$BASELINE_UNRELATED_ROWS_CHANGED"
  emit BASELINE_ROWS_AFTER "$BASELINE_ROWS_AFTER"
  emit SCAN_REMOVED "$SCAN_REMOVED"
  emit L1_KEYS_PC "$(int_or_zero "$L1_KEYS_PC")"
  emit L1_KEYS_MOBILE "$(int_or_zero "$L1_KEYS_MOBILE")"
  emit L1_VALUES_MATCH_LITERALS "$(int_or_zero "$L1_VALUES_MATCH_LITERALS")"
  emit SCOPE_DOC_NOTE_ADDED "$SCOPE_DOC_NOTE_ADDED"
  emit SCOPE_DOC_FROZEN_ROWS_CHANGED "$SCOPE_DOC_FROZEN_ROWS_CHANGED"
}

# ------------------------------------------------------------------ r5
row_r5() {
  bash scripts/check-api-doc-messages.sh --prefix user > "$WORK/parity.log" 2>&1
  DOC_PARITY_USER_EXIT=$?
  sed 's/^/# parity: /' "$WORK/parity.log"
  DOC_PARITY_USER_VIOLATION="$(int_or_zero "$(sed -n 's/^VIOLATION=//p' "$WORK/parity.log")")"
  DOC_PARITY_USER_MATCH="$(int_or_zero "$(sed -n 's/^MATCH=//p' "$WORK/parity.log")")"

  git diff "$PRE_BASE" HEAD -- "$API_DOC" | grep -E '^\+' | grep -vE '^\+\+\+' \
    > "$WORK/api-add.lines" || true
  DOC_EXAMPLE_LINES_CHANGED="$(grep -c '"message":' "$WORK/api-add.lines" || true)"
  DOC_EXAMPLE_LINES_CHANGED="$(int_or_zero "$DOC_EXAMPLE_LINES_CHANGED")"
  printf '# api.md 新增内容行总数（含非 message 行）=%s\n' \
    "$(wc -l < "$WORK/api-add.lines" | tr -d ' ')"
  sed 's/^/# doc+: /' "$WORK/api-add.lines"

  emit DOC_PARITY_USER_EXIT "$DOC_PARITY_USER_EXIT"
  emit DOC_PARITY_USER_VIOLATION "$DOC_PARITY_USER_VIOLATION"
  emit DOC_PARITY_USER_MATCH "$DOC_PARITY_USER_MATCH"
  emit DOC_EXAMPLE_LINES_CHANGED "$DOC_EXAMPLE_LINES_CHANGED"
}

# 输出先落临时文件：脚本自身写 artifact（不靠调用方重定向），同时回显到终端。
run > "$WORK/out.txt" 2>&1
rc=$?
cp "$WORK/out.txt" "$ARTIFACT"
cat "$WORK/out.txt"
echo "ARTIFACT:$ARTIFACT"
exit $rc
