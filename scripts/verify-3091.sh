#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3091.sh — evidence runner for #3091
#   P2-B3 顾客可见英文 message：public 家族（`public.go` 全域 + `api.go` 的
#   `HandleUpload` 块）文案中文化。
#
# 用法：bash scripts/verify-3091.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3091/R1-scan.txt
#       修前/修后 ASCII 文案计数 + 扫描器闸（`scan-ascii-messages.sh`
#       --check / --self-test）：
#       BATCH_FILES / BEFORE_UNIQUE / BEFORE_OCC / AFTER_NON_EXEMPT_UNIQUE /
#       AFTER_NON_EXEMPT_OCC / EXEMPT_UNIQUE / UPLOAD_TOO_LARGE_CJK /
#       ASCII_NEW_KEY / EXPR_NEW_KEY / PARSE_ERROR_COUNT /
#       SCAN_CHECK_EXIT / SELF_TEST_EXIT
#   r2  docs/evidence/3091/R2-tests.txt
#       真实测试库 + 真实 gin 路由（httptest，生产 handler）：
#       CASES_PASSED / CASES_FAILED / REGRESSION_EXIT / GO_TEST_EXIT
#   r3  docs/evidence/3091/R3-build.txt
#       编译与编译冒烟：BUILD_EXIT / COMPILE_SMOKE_EXIT
#   r4  docs/evidence/3091/R4-baseline.txt
#       基线只删不增 + admin 分支不动 + L1 键保留 + 前端零改动：
#       BASELINE_ADDED_ROWS / BASELINE_REMOVED_ROWS / PUBLIC_FILE_ASCII_ROWS /
#       UPLOAD_BLOCK_ASCII_ROWS / ADMIN_API_ROWS_UNCHANGED /
#       ADMIN_API_OCC_UNCHANGED / L1_KEYS_KEPT / L1_KEYS_WITH_EMITTERS /
#       FRONTEND_KEYS_REMOVED
#   r5  docs/evidence/3091/R5-doc-parity.txt
#       公共端点文档平价闸：DOC_PUBLIC_VIOLATIONS / DOC_PARITY_EXIT
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只负责计算取值。
#   * `verify_lib_finish` 对账**全部**合同行，因此首轮中间态 `RESULT: FAIL`
#     属预期（兄弟产物未落盘），全 5 份产物齐备后再跑一遍即全绿。
#   * r2 只用一次性测试库（127.0.0.1:15433 / tuneloop_test_3091），不碰开发库。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）；全量由 Gate-Board #2450 波次承担。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="70300bb36bb03ce16af81084d71e60e48e8082fe"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3091
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# 零用例守卫（#2852/#2918）：GTG_DISABLE 只关闭运行期 `go()` 包装器（重命令走
# heavy-run 子进程，包装器的 tee 会与锁内日志交错）；「这次到底跑了几个用例」
# 仍由显式的 `gtg_verify_log` 判定。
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

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
printf 'FIX_REF=%s\n' "$(git rev-parse "$FIX_REF")"

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }
int_or_zero() { case "${1:-}" in ''|*[!0-9]*) printf '0' ;; *) printf '%s' "$1" ;; esac; }

# ── 文案抽取（与 scripts/scan-ascii-messages.sh 的字面量口径对齐）───────────
# 口径：`"message": "<literal>"`——纯字面量，以及「ASCII 前缀 + `+ err.Error()`」
# 的首段字面量（扫描器把后者也计入字面量基线，见其头注第三形态）；`fmt.Sprintf(...)`
# 之类表达式不属字面量口径（本轮由 UPLOAD_TOO_LARGE_CJK 单独断言）。
scan_literals() { # <file> [func-scope]
  local file="$1" fn="${2:-}"
  if [ -n "$fn" ]; then
    awk -v fn="$fn" '
      index($0, "func " fn "(") == 1 { inside=1; print; next }
      inside && /^func / { inside=0 }
      inside { print }
    ' "$file"
  else
    cat "$file"
  fi | grep -oP '"message"\s*:\s*"[^"]*"' | sed -E 's/^"message"[[:space:]]*:[[:space:]]*"//; s/"$//'
}

# scan_literals_excluding_func <file> <func> — 排除某个函数后的其余部分（admin/staff 分支）。
scan_literals_excluding_func() { # <file> <func>
  local file="$1" fn="$2"
  awk -v fn="$fn" '
    index($0, "func " fn "(") == 1 { skip=1; next }
    skip && /^func / { skip=0 }
    !skip { print }
  ' "$file" | grep -oP '"message"\s*:\s*"[^"]*"' | sed -E 's/^"message"[[:space:]]*:[[:space:]]*"//; s/"$//'
}

# 纯 ASCII（不含 CJK）——扫描器的字面量命中判据。
ascii_only() { LC_ALL=C grep -P '^[\x00-\x7F]*$' || true; }
uniq_count() { sort -u | wc -l | tr -d ' '; }
occ_count() { wc -l | tr -d ' '; }

# 本单 11 个基线键（file<TAB>message），先后用于 BEFORE_* 与 BASELINE_REMOVED_ROWS。
batch_keys() {
  cat <<'KEYS'
backend/handlers/public.go	instrument id is required
backend/handlers/public.go	instrument not found
backend/handlers/public.go	failed to query pricing config
backend/handlers/public.go	sn is required
backend/handlers/api.go	No file uploaded
backend/handlers/api.go	Invalid file type. Only JPEG, PNG, GIF, WebP, MP4, WebM, MOV, PDF allowed
backend/handlers/api.go	Failed to open uploaded file
backend/handlers/api.go	failed to read image
backend/handlers/api.go	failed to decode image
backend/handlers/api.go	failed to encode WebP
backend/handlers/api.go	Failed to save file: 
KEYS
}

l1_keys() {
  cat <<'KEYS'
instrument not found
instrument id is required
sn is required
failed to query pricing config
KEYS
}

# 测试库环境（一次性 PG 容器 127.0.0.1:15433；TestMain 会克隆模板库，不碰开发库）。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3091}"
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3091}"
  export TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
  export GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
  mkdir -p "$TMPDIR" "$GOCACHE"
}

case "$MODE" in
  r1)
    # 修前快照：来自 fix 提交的父提交（不依赖工作树历史）。
    git show "$(git rev-parse "$FIX_REF")^:backend/handlers/public.go" > "$WORK/pre-public.go"
    git show "$(git rev-parse "$FIX_REF")^:backend/handlers/api.go" > "$WORK/pre-api.go"

    PUBLIC="backend/handlers/public.go"
    API="backend/handlers/api.go"

    BATCH_FILES=2
    BEFORE_UNIQUE=$(( $(scan_literals "$WORK/pre-public.go" | ascii_only | uniq_count) \
                    + $(scan_literals "$WORK/pre-api.go" HandleUpload | ascii_only | uniq_count) ))
    BEFORE_OCC=$(( $(scan_literals "$WORK/pre-public.go" | ascii_only | occ_count) \
                 + $(scan_literals "$WORK/pre-api.go" HandleUpload | ascii_only | occ_count) ))

    # 豁免清单：本单**不设豁免**（任何残留 ASCII 都必须让闸门转红）。
    EXEMPT_KEYS=""
    EXEMPT_UNIQUE=0

    scan_literals "$PUBLIC" | ascii_only | sort -u > "$WORK/after-public.keys"
    scan_literals "$API" HandleUpload | ascii_only | sort -u > "$WORK/after-upload.keys"
    cat "$WORK/after-public.keys" "$WORK/after-upload.keys" | sort -u > "$WORK/after.keys"
    AFTER_NON_EXEMPT_UNIQUE="$(uniq_count < "$WORK/after.keys")"
    AFTER_NON_EXEMPT_OCC=$(( $(scan_literals "$PUBLIC" | ascii_only | occ_count) \
                           + $(scan_literals "$API" HandleUpload | ascii_only | occ_count) ))

    # `fmt.Sprintf` 形态（扫描器盲区，计划 §1 工具盲区①）：必须已中文化。
    UPLOAD_TOO_LARGE_CJK="$(grep -c 'fmt.Sprintf("文件过大，最大支持 %dMB"' "$API" || true)"
    UPLOAD_TOO_LARGE_CJK="$(int_or_zero "$UPLOAD_TOO_LARGE_CJK")"

    echo "# 修前 public.go 命中键："
    scan_literals "$WORK/pre-public.go" | ascii_only | sort | uniq -c | sed 's/^/#   /'
    echo "# 修前 api.go HandleUpload 命中键："
    scan_literals "$WORK/pre-api.go" HandleUpload | ascii_only | sort | uniq -c | sed 's/^/#   /'
    echo "# 修后残留（应为空）："
    sed 's/^/#   /' "$WORK/after.keys"
    echo "# 豁免清单：${EXEMPT_KEYS:-<none>}"

    bash scripts/scan-ascii-messages.sh --check > "$WORK/check.log" 2>&1
    SCAN_CHECK_EXIT=$?
    cat "$WORK/check.log" | sed 's/^/# scan: /'
    ASCII_NEW_KEY="$(int_or_zero "$(sed -n 's/^NEW_ASCII=//p' "$WORK/check.log")")"
    EXPR_NEW_KEY="$(int_or_zero "$(sed -n 's/^NEW_EXPR=//p' "$WORK/check.log")")"
    PARSE_ERROR_COUNT="$(int_or_zero "$(sed -n 's/^PARSE_ERROR=//p' "$WORK/check.log")")"

    bash scripts/scan-ascii-messages.sh --self-test > "$WORK/self-test.log" 2>&1
    SELF_TEST_EXIT=$?
    tail -5 "$WORK/self-test.log" | sed 's/^/# self-test: /'

    emit BATCH_FILES "$BATCH_FILES"
    emit BEFORE_UNIQUE "$BEFORE_UNIQUE"
    emit BEFORE_OCC "$BEFORE_OCC"
    emit AFTER_NON_EXEMPT_UNIQUE "$AFTER_NON_EXEMPT_UNIQUE"
    emit AFTER_NON_EXEMPT_OCC "$AFTER_NON_EXEMPT_OCC"
    emit EXEMPT_UNIQUE "$EXEMPT_UNIQUE"
    emit UPLOAD_TOO_LARGE_CJK "$UPLOAD_TOO_LARGE_CJK"
    emit ASCII_NEW_KEY "$ASCII_NEW_KEY"
    emit EXPR_NEW_KEY "$EXPR_NEW_KEY"
    emit PARSE_ERROR_COUNT "$PARSE_ERROR_COUNT"
    emit SCAN_CHECK_EXIT "$SCAN_CHECK_EXIT"
    emit SELF_TEST_EXIT "$SELF_TEST_EXIT"
    ;;

  r2)
    test_db_env

    # 8 个子用例：7 条正向文案断言 + 1 条旧 ASCII 串负例。
    ( cd backend && heavy go test ./handlers -run '^TestPublicMessages3091$' -count=1 -v ) \
      > "$WORK/main.log" 2>&1
    GO_TEST_EXIT=$?
    grep -E '^ *--- (PASS|FAIL|SKIP): TestPublicMessages3091|^ok |^FAIL|^=== RUN   TestPublicMessages3091$' \
      "$WORK/main.log" | sed 's/^/# test: /'

    CASES_PASSED="$(grep -cE '^ *--- PASS: TestPublicMessages3091/' "$WORK/main.log" || true)"
    CASES_PASSED="$(int_or_zero "$CASES_PASSED")"
    CASES_FAILED="$(grep -cE '^ *--- FAIL: ' "$WORK/main.log" || true)"
    CASES_FAILED="$(int_or_zero "$CASES_FAILED")"

    # 零用例守卫：`-run` 零匹配 / 全 skip 时 go test 仍可能 exit 0。
    if ! gtg_verify_log "$WORK/main.log" "issue-$ISSUE-r2" | sed 's/^/# gtg: /'; then
      echo "# ZERO_CASE_GUARD_FAILED: 本单用例未真正执行" >&2
      GO_TEST_EXIT=1
    fi

    # 既有 public 回归（后端价格排序 #3047 + 响应契约 #2451）。
    ( cd backend && heavy go test ./handlers \
        -run '^(TestPublicInstrumentsPriceSort3047|TestPublicInstruments_ResponseContract_2451)$' \
        -count=1 ) > "$WORK/regression.log" 2>&1
    REGRESSION_EXIT=$?
    tail -20 "$WORK/regression.log" | sed 's/^/# regression: /'
    if ! gtg_verify_log "$WORK/regression.log" "issue-$ISSUE-r2-regression" | sed 's/^/# gtg: /'; then
      echo "# REGRESSION_ZERO_CASE: 既有 public 回归未真正执行" >&2
      REGRESSION_EXIT=1
    fi

    # ── 红样本（修前形态）：把 FIX_REF^ 的 public.go / api.go 通过 `-overlay`
    # 换回工作树，跑同一组用例 —— 断言必须转红，证明它们对「英文文案」敏感。
    mkdir -p "$WORK/prefix"
    git show "$(git rev-parse "$FIX_REF")^:backend/handlers/public.go" > "$WORK/prefix/public.go"
    git show "$(git rev-parse "$FIX_REF")^:backend/handlers/api.go" > "$WORK/prefix/api.go"
    cat > "$WORK/overlay.json" <<JSON
{"Replace": {
  "$REPO/backend/handlers/public.go": "$WORK/prefix/public.go",
  "$REPO/backend/handlers/api.go": "$WORK/prefix/api.go"
}}
JSON
    ( cd backend && heavy go test ./handlers -run '^TestPublicMessages3091$' -count=1 -overlay "$WORK/overlay.json" ) \
      > "$WORK/red.log" 2>&1
    NEG_RED_EXIT=$?
    grep -E '^ *--- (PASS|FAIL): TestPublicMessages3091/' "$WORK/red.log" | sed 's/^/# neg-red: /'
    NEG_RED_FAILED_CASES="$(int_or_zero "$(grep -cE '^ *--- FAIL: TestPublicMessages3091/' "$WORK/red.log" || true)")"
    echo "# 修前形态下的失败子用例数：$NEG_RED_FAILED_CASES（应为 8；0 表示断言对旧英文文案不敏感）"

    emit CASES_PASSED "$CASES_PASSED"
    emit CASES_FAILED "$CASES_FAILED"
    emit REGRESSION_EXIT "$REGRESSION_EXIT"
    emit GO_TEST_EXIT "$GO_TEST_EXIT"
    emit NEG_RED_EXIT "$NEG_RED_EXIT"
    emit NEG_RED_FAILED_CASES "$NEG_RED_FAILED_CASES"
    ;;

  r3)
    # TestMain 即使在 `-run '^$'` 下也会连接/克隆测试库 → 编译冒烟同样需要测试库环境。
    test_db_env

    ( cd backend && heavy go build ./... ) > "$WORK/build.log" 2>&1
    BUILD_EXIT=$?
    echo "# go build ./...(backend) 输出："
    tail -20 "$WORK/build.log" | sed 's/^/# build: /'

    # 编译冒烟：`-run '^$'` 只编译全包、不跑任何用例（P20 允许，非全量套件）。
    ( cd backend && heavy go test ./handlers -run '^$' -count=1 ) > "$WORK/smoke.log" 2>&1
    COMPILE_SMOKE_EXIT=$?
    tail -20 "$WORK/smoke.log" | sed 's/^/# smoke: /'

    emit BUILD_EXIT "$BUILD_EXIT"
    emit COMPILE_SMOKE_EXIT "$COMPILE_SMOKE_EXIT"
    ;;

  r4)
    PUBLIC="backend/handlers/public.go"
    API="backend/handlers/api.go"
    BASELINE="docs/ops/ascii-message-baseline.txt"

    git show "$(git rev-parse "$FIX_REF")^:$BASELINE" > "$WORK/pre-baseline.txt"
    git show "$(git rev-parse "$FIX_REF")^:$API" > "$WORK/pre-api.go"
    git show "$(git rev-parse "$FIX_REF")^:$PUBLIC" > "$WORK/pre-public.go"

    # 基线键 = 第 1/2 列（file<TAB>message）；计数列不参与键比较。
    cut -f1,2 "$WORK/pre-baseline.txt" | grep -v '^#' | sort -u > "$WORK/pre-baseline.keys"
    cut -f1,2 "$BASELINE" | grep -v '^#' | sort -u > "$WORK/post-baseline.keys"

    # 「新增行」= 修后出现、修前不存在的键。计数修正（同键 occurrence 变化）不算新增行。
    comm -13 "$WORK/pre-baseline.keys" "$WORK/post-baseline.keys" > "$WORK/baseline-added.keys"
    BASELINE_ADDED_ROWS="$(uniq_count < "$WORK/baseline-added.keys")"
    echo "# 基线新增键（应为空）："
    sed 's/^/#   /' "$WORK/baseline-added.keys"

    batch_keys | sort -u > "$WORK/batch.keys"
    BASELINE_REMOVED_ROWS="$(comm -23 "$WORK/batch.keys" "$WORK/post-baseline.keys" | uniq_count)"
    echo "# 本批 11 键中已从基线删除的数量：$BASELINE_REMOVED_ROWS"
    echo "# 本批键仍留在基线中的（应为空）："
    comm -12 "$WORK/batch.keys" "$WORK/post-baseline.keys" | sed 's/^/#   /'

    PUBLIC_FILE_ASCII_ROWS="$(scan_literals "$PUBLIC" | ascii_only | uniq_count)"
    UPLOAD_BLOCK_ASCII_ROWS="$(scan_literals "$API" HandleUpload | ascii_only | uniq_count)"
    echo "# 修后 public.go 残留 ASCII 行：$PUBLIC_FILE_ASCII_ROWS"
    echo "# 修后 api.go HandleUpload 残留 ASCII 行：$UPLOAD_BLOCK_ASCII_ROWS"

    ADMIN_PRE_ROWS="$(scan_literals_excluding_func "$WORK/pre-api.go" HandleUpload | ascii_only | uniq_count)"
    ADMIN_POST_ROWS="$(scan_literals_excluding_func "$API" HandleUpload | ascii_only | uniq_count)"
    ADMIN_PRE_OCC="$(scan_literals_excluding_func "$WORK/pre-api.go" HandleUpload | ascii_only | occ_count)"
    ADMIN_POST_OCC="$(scan_literals_excluding_func "$API" HandleUpload | ascii_only | occ_count)"
    echo "# api.go admin/staff 分支 ASCII 行数：修前=$ADMIN_PRE_ROWS 修后=$ADMIN_POST_ROWS"
    echo "# api.go admin/staff 分支 ASCII 次数：修前=$ADMIN_PRE_OCC 修后=$ADMIN_POST_OCC"
    if [ "$ADMIN_PRE_ROWS" = "$ADMIN_POST_ROWS" ]; then
      ADMIN_API_ROWS_UNCHANGED="$ADMIN_POST_ROWS"
    else
      ADMIN_API_ROWS_UNCHANGED="-"
    fi
    if [ "$ADMIN_PRE_OCC" = "$ADMIN_POST_OCC" ]; then
      ADMIN_API_OCC_UNCHANGED="$ADMIN_POST_OCC"
    else
      ADMIN_API_OCC_UNCHANGED="-"
    fi

    # L1 映射键：两端 errorMessages.js 都必须保留；且本批之后仍须有其它发射方
    # （否则删键才安全 —— 本单的判定是「保留」）。
    PC="frontend-pc/src/services/errorMessages.js"
    MOBILE="frontend-mobile/src/services/errorMessages.js"
    L1_KEYS_KEPT=0
    L1_KEYS_WITH_EMITTERS=0
    while IFS= read -r key; do
      [ -n "$key" ] || continue
      if grep -qF "'$key'" "$PC" && grep -qF "'$key'" "$MOBILE"; then
        L1_KEYS_KEPT=$((L1_KEYS_KEPT + 1))
      fi
      # 发射方 = 本批两个文件之外仍出现该英文串的 handler（public.go 已中文化）。
      emitters="$(grep -rlF "\"$key\"" backend/handlers --include='*.go' 2>/dev/null \
        | grep -v '_test\.go$' | grep -v "^${PUBLIC}$" | wc -l | tr -d ' ')"
      echo "# L1 键 '$key' 剩余发射方文件数：${emitters:-0}"
      if [ "${emitters:-0}" -gt 0 ]; then
        L1_KEYS_WITH_EMITTERS=$((L1_KEYS_WITH_EMITTERS + 1))
      fi
    done <<EOF
$(l1_keys)
EOF

    # 前端映射文件本单零改动（D3/D6）；键被删也计入 removed。
    git show "$(git rev-parse "$FIX_REF")^:$PC" > "$WORK/pre-pc.js"
    git show "$(git rev-parse "$FIX_REF")^:$MOBILE" > "$WORK/pre-mobile.js"
    FRONTEND_KEYS_REMOVED=0
    while IFS= read -r key; do
      [ -n "$key" ] || continue
      if grep -qF "'$key'" "$WORK/pre-pc.js" && ! grep -qF "'$key'" "$PC"; then
        FRONTEND_KEYS_REMOVED=$((FRONTEND_KEYS_REMOVED + 1))
      fi
      if grep -qF "'$key'" "$WORK/pre-mobile.js" && ! grep -qF "'$key'" "$MOBILE"; then
        FRONTEND_KEYS_REMOVED=$((FRONTEND_KEYS_REMOVED + 1))
      fi
    done <<EOF
$(l1_keys)
EOF
    echo "# 前端映射文件中被删除的 L1 键数：$FRONTEND_KEYS_REMOVED"

    emit BASELINE_ADDED_ROWS "$BASELINE_ADDED_ROWS"
    emit BASELINE_REMOVED_ROWS "$BASELINE_REMOVED_ROWS"
    emit PUBLIC_FILE_ASCII_ROWS "$PUBLIC_FILE_ASCII_ROWS"
    emit UPLOAD_BLOCK_ASCII_ROWS "$UPLOAD_BLOCK_ASCII_ROWS"
    emit ADMIN_API_ROWS_UNCHANGED "$ADMIN_API_ROWS_UNCHANGED"
    emit ADMIN_API_OCC_UNCHANGED "$ADMIN_API_OCC_UNCHANGED"
    emit L1_KEYS_KEPT "$L1_KEYS_KEPT"
    emit L1_KEYS_WITH_EMITTERS "$L1_KEYS_WITH_EMITTERS"
    emit FRONTEND_KEYS_REMOVED "$FRONTEND_KEYS_REMOVED"
    ;;

  r5)
    bash scripts/check-api-doc-messages.sh --prefix public > "$WORK/doc.log" 2>&1
    DOC_PARITY_EXIT=$?
    cat "$WORK/doc.log" | sed 's/^/# doc: /'
    DOC_PUBLIC_VIOLATIONS="$(int_or_zero "$(sed -n 's/^VIOLATION=//p' "$WORK/doc.log")")"
    # 事实行：public 段没有逐字记录错误 message 示例 → 本单无 Core Update。
    echo "# SCOPE_EXAMPLES=$(sed -n 's/^SCOPE_EXAMPLES=//p' "$WORK/doc.log")"

    emit DOC_PUBLIC_VIOLATIONS "$DOC_PUBLIC_VIOLATIONS"
    emit DOC_PARITY_EXIT "$DOC_PARITY_EXIT"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
