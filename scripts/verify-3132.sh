#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3132.sh — evidence runner for #3132（P2-B5 顾客可见英文 message：
#   申诉 / 人脸 / 所有权 / 续租残留，4 unique / 8 occ）
#
# 用法：bash scripts/verify-3132.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3132/R1-scan.txt
#       8 个站点逐函数归属：修前树（BASE_REF）与工作树对比，站点函数体内旧 ASCII 串归零、
#       目标中文各 1 处；四文件「4 键 ASCII 计数」9 → 1（余 ResolveAppeal，冻结）；
#       全仓 `scripts/scan-ascii-messages.sh --check` 无新增。
#       → P2_SITES_TOTAL / P2_SITES_CJK / P2_SITES_ASCII / BEFORE_ASCII_OCC
#         / AFTER_ASCII_OCC / OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII / SCAN_NEWKEYS
#         / SCAN_NEW_ASCII / SCAN_NEW_EXPR / SCAN_PARSE_ERROR / SCAN_CHECK_EXIT
#   r2  docs/evidence/3132/R2-tests.txt
#       受影响用例族（5 个选择器）在真实一次性测试库上的定向运行 + 全包编译冒烟，
#       并反向钉死「没有测试断言这 8 个站点」。
#       → TARGET_TESTS_EXPECTED / TARGET_TESTS_PASSED / TARGET_FAILS / TARGET_SKIPS
#         / GO_TEST_EXIT / COMPILE_SMOKE_EXIT / TEST_OLD_STRING_ASSERTIONS
#   r3  docs/evidence/3132/R3-build.txt
#       `go build ./...` + 产品 diff 纪律（只改 message + 1 行日志）。
#       → BUILD_EXIT / PRODUCT_FILES_CHANGED / MESSAGE_LINES_CHANGED
#         / NON_MESSAGE_LINES_CHANGED / LOG_PRINTF_ADDED
#   r4  docs/evidence/3132/R4-baseline.txt
#       基线 scoped 编辑（删 3 行 + 改 1 行计数）+ 两端 L1 4 键逐字对齐 + 前端零改动。
#       → BASELINE_ADDED_KEYS / BASELINE_REMOVED_KEYS / BASELINE_MODIFIED_ROWS
#         / BASELINE_UNRELATED_ROWS_CHANGED / BASELINE_APPEAL_ORDER_NOT_FOUND
#         / L1_KEYS_PC / L1_KEYS_MOBILE / L1_VALUES_MATCH_LITERALS / FRONTEND_FILES_CHANGED
#
# 「修前」基点：BASE_REF = 本单首个 `fix(issue-3132)` 提交的父提交（无 fix 提交时取 HEAD）；
#   FIX_REF = 最新 fix 提交（provenance 归属）。不得用 `FIX_REF^` 做修前快照——新增 fix
#   提交会让它变成已修复态。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3132），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式只写自己的 artifact（其余行未落盘时对账必然 FAIL，属预期）。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `go test ./...`（P20）：r2 只跑受影响用例族 + 编译冒烟 `-run '^$'`。
#
# r2 的测试库由**环境**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` /
#   `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），脚本不写死任何主机或端口；
#   数据库不可达时 `go test` 直接非 0（禁 skip），不静默判绿。
#
# 产物生成顺序（重要）：`verify_lib_finish` 对账**全部**合同行，因此兄弟产物未落盘时
#   本行末行必然 `RESULT: FAIL`（预期，不得据此跳过）。推荐首轮顺序：
#   r1 → r3 → r4 → r2（此时四份产物齐备，r2 判绿）→ 再按同一顺序跑一遍（幂等，全绿）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="49d3c26ba3256dbe10e25b9f70e90909053edf29"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="49d3c26ba3256dbe10e25b9f70e90909053edf29"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3132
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

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

if [ -z "${BASE_REF:-}" ]; then
  FIRST_FIX_REF="${FIRST_FIX_REF:-$FIX_FIRST_PIN}"
  if [ -n "$FIRST_FIX_REF" ]; then
    BASE_REF="${FIRST_FIX_REF}^"
  else
    BASE_REF="$FIX_REF"
  fi
fi
export BASE_REF

MODE_FAIL=0

# Go 链接器单次需要 >1GB 临时空间；worktree 的 /tmp 常是 tmpfs。统一落到主工作树 tmp/。
GO_TMP="${GO_TMP:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp/gotmp}"
mkdir -p "$GO_TMP" 2>/dev/null || true
export TMPDIR="$GO_TMP"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true

WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY="$WORK/body.txt"
: > "$BODY"
PROVENANCE="$WORK/provenance.txt"
# dirty 只统计**被跟踪的代码改动**，排除本单证据目录与 tmp/ —— 生成证据本身会重写
# 这些已跟踪产物，若一并计入则计划要求的 `dirty=false` 永远无法满足。
repo_dirty() {
  local out
  out="$(git status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}
provenance_line() {
  local sha short
  sha="$(git rev-parse "${FIX_REF}^{commit}" 2>/dev/null)" || return 2
  if [ "$FIX_REF" != "HEAD" ] && ! git merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
    echo "ERROR: FIX_REF=$FIX_REF is not an ancestor of HEAD (stale artifact reference)" >&2
    return 2
  fi
  short="$(git rev-parse --short=12 "$sha")"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$(repo_dirty)"
}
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

# log_token NAME FILE [DEFAULT] — 取最后一次出现的 `NAME=<int>`。
log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

PRODUCT_FILES=(appeal face_capture ownership renewal)
# 8 个站点：file|func|old ascii|new cjk
SITES=(
  'appeal.go|SubmitAppeal|order not found|未找到订单'
  'appeal.go|AgreeDamage|order not found|未找到订单'
  'face_capture.go|SubmitFaceCapture|user not found|未找到用户'
  'face_capture.go|GetFaceCaptureStatus|user not found|未找到用户'
  'ownership.go|GetOwnershipInfo|order id is required|缺少订单信息'
  'ownership.go|DownloadOwnershipCertificate|order id is required|缺少订单信息'
  'ownership.go|TriggerOwnershipTransfer|order id is required|缺少订单信息'
  'renewal.go|ConfirmRenewal|failed to create payment record|支付创建失败，请重试'
)
# 4 个 L1 键（两端 ERROR_MESSAGE_MAP 的中文值必须逐字等于目标文案）。
L1_KEYS=('order not found' 'user not found' 'order id is required' 'failed to create payment record')
L1_VALUES=('未找到订单' '未找到用户' '缺少订单信息' '支付创建失败，请重试')

snapshot_ref() {
  local ref="$1" dest="$2" f
  mkdir -p "$dest/backend/handlers"
  for f in "${PRODUCT_FILES[@]}"; do
    if ! git show "$ref:backend/handlers/$f.go" > "$dest/backend/handlers/$f.go" 2>/dev/null; then
      echo "ERROR: cannot read $ref:backend/handlers/$f.go" >&2
      return 2
    fi
  done
}

# site-scan.py — 与 `scripts/scan-ascii-messages.sh` 同口径（`"message": "<literal>"`，
# 整串不含 CJK），额外按 `^func ` 归属函数体。输出 `TOKEN=value` 与逐站点 info 行。
cat > "$WORK/site-scan.py" <<'PY'
import os
import re
import sys

MSG_RE = re.compile(r'"message":\s*"([^"]*)"')
FUNC_RE = re.compile(r'^func\s+(?:\([^)]*\)\s*)?([A-Za-z0-9_]+)\s*\(', re.M)
CJK_RE = re.compile(r'[\u4e00-\u9fff]')

before_root, after_root = sys.argv[1], sys.argv[2]
sites = []
for raw in sys.argv[3:]:
    f, fn, old, new = raw.split('|')
    sites.append((f, fn, old, new))

files = sorted({s[0] for s in sites})
keys = sorted({s[2] for s in sites})


def load(root, rel):
    path = os.path.join(root, 'backend/handlers', rel)
    if not os.path.exists(path):
        return None
    return open(path, encoding='utf-8').read()


def func_spans(text):
    starts = [(m.start(), m.group(1)) for m in FUNC_RE.finditer(text)]
    spans = {}
    for i, (start, name) in enumerate(starts):
        end = starts[i + 1][0] if i + 1 < len(starts) else len(text)
        spans[name] = (start, end)
    return spans


def body(text, spans, name):
    if name not in spans:
        return None
    s, e = spans[name]
    return text[s:e]


def key_occ(text):
    """「4 键字面量」在 `"message": "<k>"` 形态下的出现次数（同扫描器口径，整串不含 CJK）。"""
    n = 0
    for m in MSG_RE.finditer(text):
        msg = m.group(1)
        if CJK_RE.search(msg):
            continue
        if msg in keys:
            n += 1
    return n


texts_before = {f: load(before_root, f) for f in files}
texts_after = {f: load(after_root, f) for f in files}

before_total = 0
after_total = 0
for f in files:
    b, a = texts_before[f], texts_after[f]
    if b is None or a is None:
        continue
    before_total += key_occ(b)
    after_total += key_occ(a)

print('BEFORE_ASCII_OCC=%d' % before_total)
print('AFTER_ASCII_OCC=%d' % after_total)
print('P2_SITES_TOTAL=%d' % len(sites))

cjk_ok = 0
ascii_left = 0
for f, fn, old, new in sites:
    b, a = texts_before[f], texts_after[f]
    if b is None or a is None:
        print('# SITE_MISSING_FILE=%s' % f)
        continue
    b_body = body(b, func_spans(b), fn)
    a_body = body(a, func_spans(a), fn)
    if b_body is None or a_body is None:
        print('# SITE_MISSING_FUNC=%s' % fn)
        continue
    b_old = len(re.findall(r'"message":\s*"%s"' % re.escape(old), b_body))
    a_old = len(re.findall(r'"message":\s*"%s"' % re.escape(old), a_body))
    a_new = len(re.findall(r'"message":\s*"%s"' % re.escape(new), a_body))
    if a_new == 1:
        cjk_ok += 1
    if a_old > 0:
        ascii_left += 1
    print('# SITE %s:%s old_before=%d old_after=%d new_after=%d' % (f, fn, b_old, a_old, a_new))

print('P2_SITES_CJK=%d' % cjk_ok)
print('P2_SITES_ASCII=%d' % ascii_left)

# 冻结站点：appeal.go 的 ResolveAppeal（staff 分支）必须仍是英文。
text = texts_after['appeal.go']
spans = func_spans(text)
rb = body(text, spans, 'ResolveAppeal')
frozen = len(re.findall(r'"message":\s*"order not found"', rb)) if rb else 0
print('OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII=%d' % (1 if frozen >= 1 else 0))
PY

case "$MODE" in
  r1)
    ARTIFACT="$OUT_DIR/R1-scan.txt"
    BEFORE_DIR="$WORK/before"
    AFTER_DIR="$WORK/after"
    if ! snapshot_ref "${BASE_REF}" "$BEFORE_DIR"; then
      # fail-closed：无法取到修前快照时给出必然判红的取值（缺 token 不得静默通过）。
      emit P2_SITES_TOTAL 8; emit P2_SITES_CJK 0; emit P2_SITES_ASCII 8
      emit BEFORE_ASCII_OCC 0; emit AFTER_ASCII_OCC 0
      emit OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII 1
      emit SCAN_NEWKEYS 1; emit SCAN_NEW_ASCII 1; emit SCAN_NEW_EXPR 1; emit SCAN_PARSE_ERROR 1
      emit SCAN_CHECK_EXIT 2
      MODE_FAIL=1
    else
      mkdir -p "$AFTER_DIR/backend/handlers"
      for f in "${PRODUCT_FILES[@]}"; do
        cp "backend/handlers/$f.go" "$AFTER_DIR/backend/handlers/$f.go"
      done

      python3 "$WORK/site-scan.py" "$BEFORE_DIR" "$AFTER_DIR" "${SITES[@]}" > "$WORK/sites.count" 2>&1
      SITES_RC=$?
      grep '^#' "$WORK/sites.count" | tee -a "$BODY"
      if [ "$SITES_RC" -ne 0 ]; then
        echo "ERROR: site-scan.py failed (rc=$SITES_RC)" >&2
        MODE_FAIL=1
      fi

      for t in P2_SITES_TOTAL P2_SITES_CJK P2_SITES_ASCII BEFORE_ASCII_OCC AFTER_ASCII_OCC \
               OUT_OF_SCOPE_RESOLVE_APPEAL_ASCII; do
        emit "$t" "$(log_token "$t" "$WORK/sites.count" -1)"
      done

      # 全仓闸：`--check` 必须 NEW=0 / NEW_ASCII=0 / NEW_EXPR=0 / PARSE_ERROR=0。
      bash scripts/scan-ascii-messages.sh --check > "$WORK/scan-check.log" 2>&1
      SCAN_EXIT=$?
      grep -E '^(CURRENT_TOTAL|CURRENT_ROWS|BASELINE_ROWS|NEW|REMOVED|EXPR_TOTAL|EXPR_KEYS|EXPR_BASELINE_ROWS|NEW_EXPR|NEW_ASCII|PARSE_ERROR)=' \
        "$WORK/scan-check.log" | sed 's/^/# SCAN /' | tee -a "$BODY"
      emit SCAN_NEWKEYS "$(log_token NEW "$WORK/scan-check.log" -1)"
      emit SCAN_NEW_ASCII "$(log_token NEW_ASCII "$WORK/scan-check.log" -1)"
      emit SCAN_NEW_EXPR "$(log_token NEW_EXPR "$WORK/scan-check.log" -1)"
      emit SCAN_PARSE_ERROR "$(log_token PARSE_ERROR "$WORK/scan-check.log" -1)"
      emit SCAN_CHECK_EXIT "$SCAN_EXIT"
    fi
    ;;

  r2)
    ARTIFACT="$OUT_DIR/R2-tests.txt"
    info "POSTGRES_HOST=${POSTGRES_HOST:-<unset>} POSTGRES_PORT=${POSTGRES_PORT:-<unset>} POSTGRES_USER=${POSTGRES_USER:-<unset>} TUNELOOP_TEST_DB=${TUNELOOP_TEST_DB:-<node-isolated default>}"
    # 一次性运行库名必须落在白名单内（tuneloop_test_*），否则 TestMain 直接 FATAL（fail-closed）。
    export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
    TEST_SELECTOR='^(TestAgreeDamage|TestSubmitAppeal|TestFaceCapture|TestRenewal|TestApplyRenewalSideEffects)'
    info "TEST_SELECTOR=$TEST_SELECTOR"
    (
      cd "$REPO/backend" || exit 2
      heavy go test ./handlers -run "$TEST_SELECTOR" -count=1 -v
    ) > "$WORK/gotest.log" 2>&1
    GO_TEST_EXIT=$?
    strip_ansi "$WORK/gotest.log" > "$WORK/gotest.clean.log"
    grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$WORK/gotest.clean.log" \
      | sed 's/^/# GOTEST /' | tee -a "$BODY" | tail -20

    # 顶层用例（子用例 `--- PASS: X/sub` 不重复计数）。
    grep -oE '^--- PASS: [A-Za-z0-9_]+' "$WORK/gotest.clean.log" 2>/dev/null \
      | sed 's/^--- PASS: //' | sort -u > "$WORK/passed.txt"
    TARGET_TESTS_PASSED="$(grep -c . "$WORK/passed.txt" || true)"
    TARGET_TESTS_PASSED="${TARGET_TESTS_PASSED:-0}"
    TARGET_FAILS="$(grep -oE '^--- FAIL: [A-Za-z0-9_]+' "$WORK/gotest.clean.log" 2>/dev/null | sort -u | grep -c . || true)"
    TARGET_FAILS="${TARGET_FAILS:-0}"
    TARGET_SKIPS="$(grep -oE '^--- SKIP: [A-Za-z0-9_]+' "$WORK/gotest.clean.log" 2>/dev/null | sort -u | grep -c . || true)"
    TARGET_SKIPS="${TARGET_SKIPS:-0}"
    # 期望值 = 用例族在当前树上的可执行顶层用例数（选择器零匹配时自然判红）。
    (
      cd "$REPO/backend" || exit 2
      heavy go test ./handlers -run "$TEST_SELECTOR" -count=1 -list '.*'
    ) > "$WORK/list.log" 2>&1
    grep -E '^(TestAgreeDamage|TestSubmitAppeal|TestFaceCapture|TestRenewal|TestApplyRenewalSideEffects)' \
      "$WORK/list.log" 2>/dev/null | sort -u > "$WORK/expected.txt"
    TARGET_TESTS_EXPECTED="$(grep -c . "$WORK/expected.txt" || true)"
    TARGET_TESTS_EXPECTED="${TARGET_TESTS_EXPECTED:-0}"
    info "TARGET_TESTS_EXPECTED=$TARGET_TESTS_EXPECTED TARGET_TESTS_PASSED=$TARGET_TESTS_PASSED"
    if [ "$GO_TEST_EXIT" -ne 0 ]; then
      echo '--- go test output (tail) ---' >&2
      tail -40 "$WORK/gotest.clean.log" >&2
    fi
    emit TARGET_TESTS_EXPECTED "$TARGET_TESTS_EXPECTED"
    emit TARGET_TESTS_PASSED "$TARGET_TESTS_PASSED"
    emit TARGET_FAILS "$TARGET_FAILS"
    emit TARGET_SKIPS "$TARGET_SKIPS"
    emit GO_TEST_EXIT "$GO_TEST_EXIT"

    (
      cd "$REPO/backend" || exit 2
      heavy go test ./... -run '^$' -count=1
    ) > "$WORK/smoke.log" 2>&1
    COMPILE_SMOKE_EXIT=$?
    strip_ansi "$WORK/smoke.log" | grep -E '^(FAIL|ok|---|# )' | tail -15 | sed 's/^/# SMOKE /' | tee -a "$BODY"
    if [ "$COMPILE_SMOKE_EXIT" -ne 0 ]; then
      echo '--- compile smoke output (tail) ---' >&2
      strip_ansi "$WORK/smoke.log" | tail -40 >&2
    fi
    emit COMPILE_SMOKE_EXIT "$COMPILE_SMOKE_EXIT"

    # 反向钉死：测试源中「同文件行同时含本单 handler 名与旧串」的行数必须为 0。
    HANDLER_RE='SubmitAppeal|AgreeDamage|SubmitFaceCapture|GetFaceCaptureStatus|GetOwnershipInfo|DownloadOwnershipCertificate|TriggerOwnershipTransfer|ConfirmRenewal'
    OLD_RE='order not found|user not found|order id is required|failed to create payment record'
    grep -rnE "$OLD_RE" "$REPO/backend" --include='*_test.go' 2>/dev/null \
      | grep -E "$HANDLER_RE" > "$WORK/old-string-assertions.txt" || true
    TEST_OLD_STRING_ASSERTIONS="$(grep -c . "$WORK/old-string-assertions.txt" || true)"
    TEST_OLD_STRING_ASSERTIONS="${TEST_OLD_STRING_ASSERTIONS:-0}"
    sed 's/^/# OLD_STRING_ASSERTION /' "$WORK/old-string-assertions.txt" | tee -a "$BODY"
    emit TEST_OLD_STRING_ASSERTIONS "$TEST_OLD_STRING_ASSERTIONS"
    ;;

  r3)
    ARTIFACT="$OUT_DIR/R3-build.txt"
    (
      cd "$REPO/backend" || exit 2
      heavy go build ./...
    ) > "$WORK/build.log" 2>&1
    BUILD_EXIT=$?
    strip_ansi "$WORK/build.log" | tail -10 | sed 's/^/# BUILD /' | tee -a "$BODY"
    if [ "$BUILD_EXIT" -ne 0 ]; then
      echo '--- go build output (tail) ---' >&2
      strip_ansi "$WORK/build.log" | tail -40 >&2
    fi
    emit BUILD_EXIT "$BUILD_EXIT"

    # 产品 diff 纪律：本单 fix/base 差分只允许 message 字面量 + 1 行 log.Printf。
    git diff -U0 "${BASE_REF}" HEAD -- backend/handlers > "$WORK/product.diff" 2>/dev/null || true
    CHANGED_LINES="$WORK/changed.lines"
    grep -E '^[+-]' "$WORK/product.diff" | grep -vE '^(\+\+\+|---)' > "$CHANGED_LINES" || true
    TOTAL_CHANGED="$(grep -c . "$CHANGED_LINES" || true)"
    MESSAGE_CHANGED="$(grep -c '"message":' "$CHANGED_LINES" || true)"
    TOTAL_CHANGED="${TOTAL_CHANGED:-0}"
    MESSAGE_CHANGED="${MESSAGE_CHANGED:-0}"
    NON_MESSAGE_CHANGED=$((TOTAL_CHANGED - MESSAGE_CHANGED))
    PRODUCT_FILES_CHANGED="$(git diff --name-only "${BASE_REF}" HEAD -- backend/handlers 2>/dev/null \
      | grep -E '\.go$' | grep -vc '_test\.go$' || true)"
    PRODUCT_FILES_CHANGED="${PRODUCT_FILES_CHANGED:-0}"
    LOG_PRINTF_ADDED="$(grep -E '^\+' "$CHANGED_LINES" | grep -c 'log\.Printf' || true)"
    LOG_PRINTF_ADDED="${LOG_PRINTF_ADDED:-0}"
    info "changed_lines=$TOTAL_CHANGED message_lines=$MESSAGE_CHANGED non_message_lines=$NON_MESSAGE_CHANGED product_files=$PRODUCT_FILES_CHANGED"
    grep -E '^[+-]' "$CHANGED_LINES" | sed 's/^/# DIFFLINE /' | tee -a "$BODY" | head -40
    emit PRODUCT_FILES_CHANGED "$PRODUCT_FILES_CHANGED"
    emit MESSAGE_LINES_CHANGED "$MESSAGE_CHANGED"
    emit NON_MESSAGE_LINES_CHANGED "$NON_MESSAGE_CHANGED"
    emit LOG_PRINTF_ADDED "$LOG_PRINTF_ADDED"
    ;;

  r4)
    ARTIFACT="$OUT_DIR/R4-baseline.txt"
    BASELINE="docs/ops/ascii-message-baseline.txt"
    if ! git show "${BASE_REF}:$BASELINE" > "$WORK/base.before" 2>/dev/null; then
      echo "ERROR: cannot read ${BASE_REF}:$BASELINE" >&2
      # fail-closed：无法取到修前基线时给出必然判红的取值。
      emit BASELINE_ADDED_KEYS 1; emit BASELINE_REMOVED_KEYS 0; emit BASELINE_MODIFIED_ROWS 0
      emit BASELINE_UNRELATED_ROWS_CHANGED 0; emit BASELINE_APPEAL_ORDER_NOT_FOUND 1
      emit L1_KEYS_PC 0; emit L1_KEYS_MOBILE 0; emit L1_VALUES_MATCH_LITERALS 0
      emit FRONTEND_FILES_CHANGED 0
      MODE_FAIL=1
    else
      cp "$BASELINE" "$WORK/base.after"

      python3 - "$WORK/base.before" "$WORK/base.after" > "$WORK/diff.log" <<'PY'
import sys

BATCH = (
    'backend/handlers/appeal.go',
    'backend/handlers/face_capture.go',
    'backend/handlers/ownership.go',
    'backend/handlers/renewal.go',
)


def rows(path):
    out = {}
    for ln in open(path, encoding='utf-8'):
        if ln.startswith('#') or not ln.strip():
            continue
        parts = ln.rstrip('\n').split('\t')
        if len(parts) != 3:
            continue
        out[(parts[0], parts[1])] = int(parts[2])
    return out


before = rows(sys.argv[1])
after = rows(sys.argv[2])

added = [k for k in after if k not in before]
removed = [k for k in before if k not in after]
modified = [(k, before[k], after[k]) for k in before
            if k in after and before[k] != after[k]]
unrelated = []
for k in set(before) | set(after):
    if k[0] in BATCH:
        continue
    if before.get(k) != after.get(k):
        unrelated.append((k, before.get(k), after.get(k)))

for k in added:
    print('# BASELINE_ADDED_ROW=%s|%s' % k)
for k in removed:
    print('# BASELINE_REMOVED_ROW=%s|%s' % k)
for k, b, a in modified:
    print('# BASELINE_MODIFIED_ROW=%s|%s|%d->%d' % (k[0], k[1], b, a))
for k, b, a in unrelated:
    print('# BASELINE_UNRELATED_CHANGED=%s|%s|%s->%s' % (k[0], k[1], b, a))

print('BASELINE_ADDED_KEYS=%d' % len(added))
print('BASELINE_REMOVED_KEYS=%d' % len(removed))
print('BASELINE_MODIFIED_ROWS=%d' % len(modified))
print('BASELINE_UNRELATED_ROWS_CHANGED=%d' % len(unrelated))
print('BASELINE_APPEAL_ORDER_NOT_FOUND=%d' % after.get(
    ('backend/handlers/appeal.go', 'order not found'), 0))
PY
      grep '^#' "$WORK/diff.log" | tee -a "$BODY" | head -30
      for t in BASELINE_ADDED_KEYS BASELINE_REMOVED_KEYS BASELINE_MODIFIED_ROWS \
               BASELINE_UNRELATED_ROWS_CHANGED BASELINE_APPEAL_ORDER_NOT_FOUND; do
        emit "$t" "$(log_token "$t" "$WORK/diff.log" -1)"
      done

      # 两端 ERROR_MESSAGE_MAP：4 个 L1 键必须仍在，且中文值逐字等于新文案。
      PC="frontend-pc/src/services/errorMessages.js"
      MOBILE="frontend-mobile/src/services/errorMessages.js"
      L1_PC=0
      L1_MOBILE=0
      L1_MATCH=0
      for i in "${!L1_KEYS[@]}"; do
        k="${L1_KEYS[$i]}"
        v="${L1_VALUES[$i]}"
        pc_key=0
        mobile_key=0
        grep -Fq "'$k'" "$PC" 2>/dev/null && pc_key=1
        grep -Fq "'$k'" "$MOBILE" 2>/dev/null && mobile_key=1
        L1_PC=$((L1_PC + pc_key))
        L1_MOBILE=$((L1_MOBILE + mobile_key))
        if grep -Fq "'$k': '$v'" "$PC" 2>/dev/null && grep -Fq "'$k': '$v'" "$MOBILE" 2>/dev/null; then
          L1_MATCH=$((L1_MATCH + 1))
          info "L1_KEY_OK=$k=$v"
        else
          info "L1_KEY_MISMATCH=$k expected=$v"
        fi
      done
      emit L1_KEYS_PC "$L1_PC"
      emit L1_KEYS_MOBILE "$L1_MOBILE"
      emit L1_VALUES_MATCH_LITERALS "$L1_MATCH"

      FRONTEND_CHANGED="$(git diff --name-only "${BASE_REF}" HEAD -- \
        frontend-pc frontend-mobile 2>/dev/null | grep -c . || true)"
      FRONTEND_CHANGED="${FRONTEND_CHANGED:-0}"
      info "FRONTEND_FILES_CHANGED=$FRONTEND_CHANGED"
      emit FRONTEND_FILES_CHANGED "$FRONTEND_CHANGED"
    fi
    ;;
esac

# --- 写 artifact：首行 provenance + 合同 token 行，末行由对账结果决定 ---
mkdir -p "$OUT_DIR"
if [ "${MODE_FAIL:-0}" = "1" ]; then
  {
    cat "$PROVENANCE"
    cat "$BODY"
    printf 'RESULT: FAIL\n'
  } > "$ARTIFACT"
  echo "ERROR: $MODE 的机器断言未通过（见上方对应行）" >&2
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
exit "$FINISH_RC"
