#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3090.sh — evidence runner for #3090
#   P2-B2 顾客可见英文 message：orders 家族（`userOptionalAuth` 顾客可达分支
#   的 3 个 L1 键中文收口；staff-only 分支保持英文）。
#
# 用法：bash scripts/verify-3090.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3090/R1-scan.txt
#       修前/修后 ASCII 站点计数 + 扫描器闸：
#       BEFORE_ORDER_UNIQUE / BEFORE_ORDER_OCC / AFTER_ORDER_UNIQUE /
#       AFTER_ORDER_OCC / AFTER_ORDER_NOT_FOUND / AFTER_ORDER_ID_REQUIRED /
#       AFTER_ORDER_INSTRUMENT_NOT_FOUND / OUT_OF_SCOPE_SITES /
#       ORDER_TERMINATE_UNIQUE / TRANSIT_ORDER_UNIQUE / NEW_ASCII / SCAN_CHECK_EXIT
#   r2  docs/evidence/3090/R2-diff.txt
#       契约不变（只改 `"message"` 字面量）：PRODUCT_FILES_CHANGED /
#       MESSAGE_LINES_CHANGED / NON_MESSAGE_LINES_CHANGED
#   r3  docs/evidence/3090/R3-tests-build.txt
#       编译 + 定向回归：BUILD_EXIT / COMPILE_SMOKE_EXIT / GO_TEST_EXIT /
#       TEST_FAIL_LINES / OPTIONAL_BODY_SUBTESTS / FLIPPED_E2E_ROWS / STAFF_ROW_ENGLISH
#   r4  docs/evidence/3090/R4-baseline-map.txt
#       基线 scoped 变更 + L1 映射不动点：BASELINE_ADDED_KEYS /
#       BASELINE_REMOVED_KEYS / BASELINE_UNRELATED_ROWS_CHANGED /
#       BASELINE_ORDER_ROWS / BASELINE_ORDER_NOT_FOUND /
#       BASELINE_ORDER_ID_REQUIRED / L1_KEYS_PC / L1_KEYS_MOBILE /
#       L1_VALUES_MATCH_LITERALS
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 逐行对账计划 `## Evidence Contract`）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只负责计算取值，
#     不手抄常量（`emit` 只做形态校验）。
#   * `verify_lib_finish` 对账**全部** 4 行合同，因此首轮中间态 `RESULT: FAIL`
#     属预期（兄弟产物未落盘）；4 份产物齐备后再跑一遍即全绿。
#   * r3 只用一次性测试库（127.0.0.1:15433 / tuneloop_test_3090），不碰开发库。
#   * 修前快照一律取**第一个** fix 提交的父提交（`<first-fix>^`），不依赖工作树历史。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）；
#     不跑全量 `go test ./...`（P20），全量由 Gate-Board #2450 波次承担。
#   * 产物由脚本自身写盘（不是靠调用方重定向），避免旧产物冒充新证据。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="1f2150951fadee96e8e08c8887c463d47d9ecb25"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="1f2150951fadee96e8e08c8887c463d47d9ecb25"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,42p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3090
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

case "$MODE" in
  r1) ARTIFACT="$OUT_DIR/R1-scan.txt" ;;
  r2) ARTIFACT="$OUT_DIR/R2-diff.txt" ;;
  r3) ARTIFACT="$OUT_DIR/R3-tests-build.txt" ;;
  r4) ARTIFACT="$OUT_DIR/R4-baseline-map.txt" ;;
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

# 修前基准 = 第一个 fix(issue-3090) 提交的父提交（计划 G0 的 `<first-fix>^`）。
FIX_FIRST="${FIX_FIRST:-$FIX_FIRST_PIN}"
if [ -z "$FIX_FIRST" ]; then
  echo "ERROR: no fix(issue-$ISSUE) commit found; run r1..r4 after the fix commit lands" >&2
  exit 2
fi
export FIX_REF="${FIX_REF:-$FIX_FIRST}"
PRE_BASE="$(git rev-parse "$FIX_FIRST^")"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

ORDER="backend/handlers/order.go"
TERMINATE="backend/handlers/order_terminate.go"
TRANSIT="backend/handlers/transit_order.go"
BASELINE="docs/ops/ascii-message-baseline.txt"
TESTFILE="backend/handlers/bind_migration_2881_test.go"
PC="frontend-pc/src/services/errorMessages.js"
MOBILE="frontend-mobile/src/services/errorMessages.js"

# staff-only（authRequired / debug）函数：本单不得改动（D2）。
OUT_OF_SCOPE_FUNCS=(PickupOrder CancelOrder StaffCancelOrder AdminUpdateOrder)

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
      index($0, "func " fn "(") == 1 { inside=1; next }
      inside && /^func / { inside=0 }
      inside { print }
    ' "$file"
  else
    cat "$file"
  fi | grep -oE '"message": *"[^"]*"' 2>/dev/null \
      | sed -E 's/^"message": *"//; s/"$//' \
      | ascii_only || true
}

# 一次性 PG（127.0.0.1:15433）；TestMain 会克隆模板库，不碰开发库。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3090}"
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3090}"
  # 构建临时目录/缓存放 $HOME（worktree 位于 tmpfs，配额外溢会让编译假红；
  # 同族先例 scripts/verify-3013.sh 亦用 $HOME/.cache/ocbuild-<issue>）。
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
  esac

  # 末行 RESULT 由 verify_lib_finish 对账计划 ## Evidence Contract 后输出。
  verify_lib_finish "$ISSUE"
}

# ------------------------------------------------------------------ r1
row_r1() {
  git show "$PRE_BASE:$ORDER" > "$WORK/pre-order.go" || exit 2

  BEFORE_ORDER_UNIQUE="$(message_literals "$WORK/pre-order.go" | uniq_count)"
  BEFORE_ORDER_OCC="$(message_literals "$WORK/pre-order.go" | occ_count)"

  AFTER_ORDER_UNIQUE="$(message_literals "$ORDER" | uniq_count)"
  AFTER_ORDER_OCC="$(message_literals "$ORDER" | occ_count)"
  AFTER_ORDER_NOT_FOUND="$(message_literals "$ORDER" | grep -cxF 'order not found' || true)"
  AFTER_ORDER_ID_REQUIRED="$(message_literals "$ORDER" | grep -cxF 'order_id is required' || true)"
  AFTER_ORDER_INSTRUMENT_NOT_FOUND="$(message_literals "$ORDER" | grep -cxF 'instrument not found' || true)"
  AFTER_ORDER_NOT_FOUND="$(int_or_zero "$AFTER_ORDER_NOT_FOUND")"
  AFTER_ORDER_ID_REQUIRED="$(int_or_zero "$AFTER_ORDER_ID_REQUIRED")"
  AFTER_ORDER_INSTRUMENT_NOT_FOUND="$(int_or_zero "$AFTER_ORDER_INSTRUMENT_NOT_FOUND")"

  # 批外（staff-only）站点：按函数逐一定位，任何一条被顺手中文化都会让计数下降。
  OUT_OF_SCOPE_SITES=0
  for fn in "${OUT_OF_SCOPE_FUNCS[@]}"; do
    n="$(message_literals "$ORDER" "$fn" | occ_count)"
    n="$(int_or_zero "$n")"
    echo "# $fn 的 ASCII 站点数：$n"
    OUT_OF_SCOPE_SITES=$((OUT_OF_SCOPE_SITES + n))
  done

  ORDER_TERMINATE_UNIQUE="$(message_literals "$TERMINATE" | uniq_count)"
  TRANSIT_ORDER_UNIQUE="$(message_literals "$TRANSIT" | uniq_count)"

  bash scripts/scan-ascii-messages.sh --check > "$WORK/check.log" 2>&1
  SCAN_CHECK_EXIT=$?
  sed 's/^/# scan: /' "$WORK/check.log"
  NEW_ASCII="$(int_or_zero "$(sed -n 's/^NEW_ASCII=//p' "$WORK/check.log")")"

  echo "# 修前 order.go 命中键（$PRE_BASE）："
  message_literals "$WORK/pre-order.go" | sort | uniq -c | sed 's/^/#   /'
  echo "# 修后 order.go 残留键（应只剩 staff 分支的两个键）："
  message_literals "$ORDER" | sort | uniq -c | sed 's/^/#   /'

  emit BEFORE_ORDER_UNIQUE "$BEFORE_ORDER_UNIQUE"
  emit BEFORE_ORDER_OCC "$BEFORE_ORDER_OCC"
  emit AFTER_ORDER_UNIQUE "$AFTER_ORDER_UNIQUE"
  emit AFTER_ORDER_OCC "$AFTER_ORDER_OCC"
  emit AFTER_ORDER_NOT_FOUND "$AFTER_ORDER_NOT_FOUND"
  emit AFTER_ORDER_ID_REQUIRED "$AFTER_ORDER_ID_REQUIRED"
  emit AFTER_ORDER_INSTRUMENT_NOT_FOUND "$AFTER_ORDER_INSTRUMENT_NOT_FOUND"
  emit OUT_OF_SCOPE_SITES "$OUT_OF_SCOPE_SITES"
  emit ORDER_TERMINATE_UNIQUE "$ORDER_TERMINATE_UNIQUE"
  emit TRANSIT_ORDER_UNIQUE "$TRANSIT_ORDER_UNIQUE"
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
  PRODUCT_FILES_CHANGED="${#product[@]}"
  echo "# 产品文件：${product[*]:-<none>}"

  : > "$WORK/product.diff"
  if [ "$PRODUCT_FILES_CHANGED" -gt 0 ]; then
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

  emit PRODUCT_FILES_CHANGED "$PRODUCT_FILES_CHANGED"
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

  # 定向用例：可选 body 契约（含本单 2 条翻转断言）+ 订单链回归。
  TARGETED_RUN='^(TestBindMigration2881_OptionalBody|TestBindMigration2881_BusinessBranch|TestBindMigration2881_BindFailure|TestReturnOrder_2062_Audit|TestGetOrder_FeeDetail_Unsettled|TestGetOrder_FeeDetail_Settled)$'
  ( cd backend && heavy go test ./handlers -run "$TARGETED_RUN" -count=1 -v ) > "$WORK/test.log" 2>&1
  GO_TEST_RAW_EXIT=$?
  GO_TEST_EXIT=$GO_TEST_RAW_EXIT
  printf '# targeted-run: raw_exit=%s log_lines=%s log_bytes=%s\n' \
    "$GO_TEST_RAW_EXIT" \
    "$(wc -l < "$WORK/test.log" | tr -d ' ')" \
    "$(wc -c < "$WORK/test.log" | tr -d ' ')"
  grep -E '^ *--- (PASS|FAIL|SKIP): |^ok |^FAIL|^PASS' "$WORK/test.log" | sed 's/^/# test: /'

  if ! gtg_verify_log "$WORK/test.log" "issue-$ISSUE-r3" | sed 's/^/# gtg: /'; then
    echo "# ZERO_CASE_GUARD_FAILED: 本单定向用例未真正执行" >&2
    GO_TEST_EXIT=1
  fi

  TEST_FAIL_LINES="$(grep -cE '^ *--- FAIL: ' "$WORK/test.log" || true)"
  TEST_FAIL_LINES="$(int_or_zero "$TEST_FAIL_LINES")"
  OPTIONAL_BODY_SUBTESTS="$(grep -cE '^ *--- PASS: TestBindMigration2881_OptionalBody/' "$WORK/test.log" || true)"
  OPTIONAL_BODY_SUBTESTS="$(int_or_zero "$OPTIONAL_BODY_SUBTESTS")"

  # 翻转断言 / 保持断言：从测试源逐行派生（禁止手填）。
  FLIPPED_E2E_ROWS="$(grep -cF 'eofMessage: "未找到订单",' "$TESTFILE" || true)"
  FLIPPED_E2E_ROWS="$(int_or_zero "$FLIPPED_E2E_ROWS")"
  STAFF_ROW_ENGLISH="$(awk '
    /key: "ORDER_STAFF_CANCEL"/ { inside = 1 }
    inside && /eofMessage: "order not found"/ { print "hit"; inside = 0 }
    inside && /^[[:space:]]*\},[[:space:]]*$/ { inside = 0 }
  ' "$TESTFILE" | grep -c hit || true)"
  STAFF_ROW_ENGLISH="$(int_or_zero "$STAFF_ROW_ENGLISH")"

  # 红样本（修前形态）：用 `-overlay` 把 order.go 换回 `<first-fix>^` 的版本，跑同一组
  # 翻转断言 —— 必须转红（ORDER_PAY / ORDER_RETURN 两例），证明断言对「英文文案」敏感。
  # 结果以 `#` 诊断行记录（不属合同 token）。
  git show "$PRE_BASE:$ORDER" > "$WORK/prefix-order.go" || exit 2
  cat > "$WORK/overlay.json" <<JSON
{"Replace": {"$REPO/$ORDER": "$WORK/prefix-order.go"}}
JSON
  ( cd backend && heavy go test ./handlers -run '^TestBindMigration2881_OptionalBody$' \
      -count=1 -v -overlay "$WORK/overlay.json" ) > "$WORK/red.log" 2>&1
  NEG_RED_EXIT=$?
  NEG_RED_FAILED="$(grep -cE '^ *--- FAIL: TestBindMigration2881_OptionalBody/(ORDER_PAY|ORDER_RETURN) ' "$WORK/red.log" || true)"
  printf '# neg-red: exit=%s flipped_rows_failed=%s（修前英文形态下两例必须 FAIL）\n' \
    "$NEG_RED_EXIT" "$(int_or_zero "$NEG_RED_FAILED")"

  emit BUILD_EXIT "$BUILD_EXIT"
  emit COMPILE_SMOKE_EXIT "$COMPILE_SMOKE_EXIT"
  emit GO_TEST_EXIT "$GO_TEST_EXIT"
  emit TEST_FAIL_LINES "$TEST_FAIL_LINES"
  emit OPTIONAL_BODY_SUBTESTS "$OPTIONAL_BODY_SUBTESTS"
  emit FLIPPED_E2E_ROWS "$FLIPPED_E2E_ROWS"
  emit STAFF_ROW_ENGLISH "$STAFF_ROW_ENGLISH"
}

# ------------------------------------------------------------------ r4
row_r4() {
  git show "$PRE_BASE:$BASELINE" > "$WORK/pre-baseline.txt" || exit 2

  # 键 = file<TAB>message（第 3 列计数不参与键比较）。
  cut -f1,2 "$WORK/pre-baseline.txt" | grep -v '^#' | sort -u > "$WORK/pre.keys"
  cut -f1,2 "$BASELINE" | grep -v '^#' | sort -u > "$WORK/post.keys"
  BASELINE_ADDED_KEYS="$(comm -13 "$WORK/pre.keys" "$WORK/post.keys" | uniq_count)"
  BASELINE_REMOVED_KEYS="$(comm -23 "$WORK/pre.keys" "$WORK/post.keys" | uniq_count)"
  echo "# 基线新增键（应为空）："
  comm -13 "$WORK/pre.keys" "$WORK/post.keys" | sed 's/^/#   /'
  echo "# 基线删除键（应只有 order.go → instrument not found）："
  comm -23 "$WORK/pre.keys" "$WORK/post.keys" | sed 's/^/#   /'

  # 非 order.go 行（含计数）必须零改动 → scoped 编辑的反向钉子。
  grep -v '^#' "$WORK/pre-baseline.txt" | grep -vF "$ORDER	" | sort > "$WORK/pre.other"
  grep -v '^#' "$BASELINE" | grep -vF "$ORDER	" | sort > "$WORK/post.other"
  BASELINE_UNRELATED_ROWS_CHANGED="$(comm -3 "$WORK/pre.other" "$WORK/post.other" | wc -l | tr -d ' ')"
  BASELINE_UNRELATED_ROWS_CHANGED="$(int_or_zero "$BASELINE_UNRELATED_ROWS_CHANGED")"

  BASELINE_ORDER_ROWS="$(grep -cF "$ORDER	" "$BASELINE" || true)"
  BASELINE_ORDER_ROWS="$(int_or_zero "$BASELINE_ORDER_ROWS")"
  BASELINE_ORDER_NOT_FOUND="$(awk -F'\t' -v f="$ORDER" '$1 == f && $2 == "order not found" { print $3 }' "$BASELINE")"
  BASELINE_ORDER_ID_REQUIRED="$(awk -F'\t' -v f="$ORDER" '$1 == f && $2 == "order_id is required" { print $3 }' "$BASELINE")"
  BASELINE_ORDER_NOT_FOUND="$(int_or_zero "$BASELINE_ORDER_NOT_FOUND")"
  BASELINE_ORDER_ID_REQUIRED="$(int_or_zero "$BASELINE_ORDER_ID_REQUIRED")"
  echo "# 修后基线中 order.go 行："
  grep -F "$ORDER	" "$BASELINE" | sed 's/^/#   /'

  # L1 映射不动点：3 个键在两端仍存在，且中文化与新字面量逐字相等（顾客可见文本零变化）。
  local l1
  l1="$(python3 - "$PC" "$MOBILE" "$ORDER" <<'PY'
import re, sys

pc_path, mobile_path, order_path = sys.argv[1], sys.argv[2], sys.argv[3]
# 键 → 期望中文（逐字等于计划 §0.C；本单不改映射表，只校验不动点）
KEYS = ["order not found", "order_id is required", "instrument not found"]

def load_map(path):
    text = open(path, encoding="utf-8").read()
    return dict(re.findall(r"'([^']+)'\s*:\s*'([^']*)'", text))

pc, mobile = load_map(pc_path), load_map(mobile_path)
literals = set(re.findall(r'"message":\s*"([^"]*)"', open(order_path, encoding="utf-8").read()))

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

  emit BASELINE_ADDED_KEYS "$BASELINE_ADDED_KEYS"
  emit BASELINE_REMOVED_KEYS "$BASELINE_REMOVED_KEYS"
  emit BASELINE_UNRELATED_ROWS_CHANGED "$BASELINE_UNRELATED_ROWS_CHANGED"
  emit BASELINE_ORDER_ROWS "$BASELINE_ORDER_ROWS"
  emit BASELINE_ORDER_NOT_FOUND "$BASELINE_ORDER_NOT_FOUND"
  emit BASELINE_ORDER_ID_REQUIRED "$BASELINE_ORDER_ID_REQUIRED"
  emit L1_KEYS_PC "$L1_KEYS_PC"
  emit L1_KEYS_MOBILE "$L1_KEYS_MOBILE"
  emit L1_VALUES_MATCH_LITERALS "$L1_VALUES_MATCH_LITERALS"
}

# 输出先落临时文件：脚本自身写 artifact（不靠调用方重定向），同时回显到终端。
run > "$WORK/out.txt" 2>&1
rc=$?
cp "$WORK/out.txt" "$ARTIFACT"
cat "$WORK/out.txt"
echo "ARTIFACT:$ARTIFACT"
exit $rc
