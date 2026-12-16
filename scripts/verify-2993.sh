#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2993.sh — evidence runner for #2993 (home price-sort fetch trim
# + instance cache).
#
# Row definitions (Accepted Plan #2993 Rev 2 / Evidence Contract §5):
#   r1  首屏页串行 + 其余并发：3 请求 / 2 轮 / 并发 2 / 221 条
#                                        → docs/evidence/2993/R1-parallel.txt
#   r2  并发页失败：不提交部分结果 + 模式回退 + toast
#                                        → docs/evidence/2993/R2-failure.txt
#   r3  卡片载荷 11 键白名单 + images≤1 + 展示价字段保留 + 字节比
#                                        → docs/evidence/2993/R3-trim.txt
#   r4  分类级实例缓存：回切 0 请求且顺序稳定（H5 + weapp）
#                                        → docs/evidence/2993/R4-cache-hit.txt
#   r5  缓存 TTL 60s / LRU 3 / key 组合 → docs/evidence/2993/R5-cache-unit.txt
#   r6  返回页面即失效（weapp useDidShow / H5 重挂载）
#                                        → docs/evidence/2993/R6-invalidation.txt
#   r7  计时点关闭零副作用 / 开启 4 个 mark / t3 来自提交后路径
#                                        → docs/evidence/2993/R7-perf-meter.txt
#   r8  定向冒烟（本单 2 个用例文件）+ 改动文件 eslint + 排除集合为空
#                                        → docs/evidence/2993/R8-verify.txt
#   r9  文档口径（并发 / 白名单 / TTL+失效 / 两端等价）
#                                        → docs/evidence/2993/R9-doc.txt
#
# 用法：bash scripts/verify-2993.sh r1|r2|r3|r4|r5|r6|r7|r8|r9
# 产物：首行 `# build=1.0.<fix短码> # commit=<fix full sha> # dirty=<bool>`
#       次行 `GENERATED_AT_HEAD=<sha>`；末行 `# RESULT=PASS|FAIL`
# 只输出 TOKEN=VALUE 与汇总行，不回显裸全量套件命令（P20 / D12）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="eb37b65c0a45d15b4a9e8d288a36dd14d1978ea6"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7|r8|r9>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2993
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
FM="frontend-mobile"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

# ---- Node 22 is mandatory (Taro v4 breaks on Node 24) ----
if [ -s "$HOME/.nvm/nvm.sh" ]; then
  # shellcheck disable=SC1091
  . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1
  nvm use 22 >/dev/null 2>&1 || true
fi
NODE_V="$(node -v 2>/dev/null || true)"
case "$NODE_V" in
  v22.*) ;;
  *) echo "FATAL: node 22 required (found ${NODE_V:-none})" >&2; exit 2 ;;
esac

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ":(exclude)tmp/")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

RC=0
LOG="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
RAW="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-raw-XXXXXX.log")" || exit 2
TOKENS="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-tokens-XXXXXX.log")" || exit 2
trap 'rm -f "$RAW" "$TOKENS"' EXIT
: > "$LOG"
: > "$TOKENS"
export VERIFY_TOKEN_FILE="$TOKENS"

finish() { # artifact-name
  local art="$OUT_DIR/$1"
  if [ "$RC" = "0" ]; then printf '# RESULT=PASS\n' >> "$LOG"; else printf '# RESULT=FAIL\n' >> "$LOG"; fi
  { printf '%s\n%s\n' "$PROV" "GENERATED_AT_HEAD=$HEAD_SHA"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

expect_token() { # KEY EXPECTED
  local key=$1 want=$2 got
  got="$(grep -E "^${key}=" "$LOG" | tail -1 | cut -d= -f2-)"
  if [ "$got" != "$want" ]; then
    echo "ASSERT_FAIL: ${key}=${got:-<missing>} (want $want)" >&2
    RC=1
  fi
}

extract_tokens() { # raw-log prefix
  grep -hE "^${1}_[A-Z0-9_]+=[^ ]*$" "$2" "$TOKENS" | sort -u >> "$LOG" || true
}

# expect_row_test <TAG>: the row's own case must have run — its unique
# `RN_OK=1` token is only emitted by that case.
expect_row_test() { # TAG
  if ! grep -Eq "^${1}_OK=1$" "$LOG"; then
    echo "ASSERT_FAIL: row case ${1} did not run (no ${1}_OK token)" >&2
    RC=1
  fi
  echo "ROW_CASE_${1}=1" >> "$LOG"
}

# run_file <artifact-tag> <test files...>
# Runs only the #2993 test files (never the whole page-smoke suite — D12) and
# captures the `RN_TOKEN=value` lines the cases print. Vitest drops console
# output when `-t` filters tests, so rows run whole files and assert the row's
# own case still executed.
run_file() {
  local tag=$1; shift
  local args=(npx vitest run --config vitest.config.js)
  local file
  for file in "$@"; do args+=("$file"); done
  ( cd "$FM" && heavy "${args[@]}" ) > "$RAW" 2>&1
  local rc=$?
  echo "VITEST_EXIT_${tag}=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1
  grep -E '^ +(✓|×|✗) ' "$RAW" >> "$LOG" 2>/dev/null || true
  grep -E '^(Test Files|Tests) ' "$RAW" >> "$LOG" 2>/dev/null || true
}


case "$MODE" in
r1)
  run_file R1 scripts/page-smoke/home-sort.test.jsx
  extract_tokens R1 "$RAW"
  expect_row_test R1
  expect_token R1_REQUESTS 3
  expect_token R1_ROUNDS 2
  expect_token R1_MAX_INFLIGHT 2
  expect_token R1_ITEMS 221
  expect_token R1_OK 1
  finish R1-parallel.txt
  ;;
r2)
  run_file R2 scripts/page-smoke/home-sort.test.jsx
  extract_tokens R2 "$RAW"
  expect_row_test R2
  expect_token R2_PRICE_REQUESTS 3
  expect_token R2_ITEMS 50
  expect_token R2_LABEL default
  expect_token R2_TOAST 1
  expect_token R2_OK 1
  finish R2-failure.txt
  ;;
r3)
  run_file R3 scripts/page-smoke/home-sort.test.jsx
  extract_tokens R3 "$RAW"
  expect_row_test R3
  expect_token R3_KEYS 11
  expect_token R3_IMAGES_MAX 1
  expect_token R3_PRICING_KEPT 1
  expect_token R3_BYTES_RATIO_OK 1
  expect_token R3_DROPPED 3
  expect_token R3_OK 1
  finish R3-trim.txt
  ;;
r4)
  run_file R4 scripts/page-smoke/home-sort.test.jsx
  extract_tokens R4 "$RAW"
  expect_row_test R4
  expect_token R4_H5_HIT_REQUESTS 0
  expect_token R4_WEAPP_HIT_REQUESTS 0
  expect_token R4_H5_ORDER_STABLE 1
  expect_token R4_WEAPP_ORDER_STABLE 1
  expect_token R4_H5_ORDER_SENSITIVE_NEG 1
  expect_token R4_WEAPP_ORDER_SENSITIVE_NEG 1
  # 合同名（Rev 4 §4 R4）: 两端聚合的逆序负例
  expect_token R4_ORDER_SENSITIVE_NEG 1
  expect_token R4_OK 1
  finish R4-cache-hit.txt
  ;;
r5)
  run_file R5 scripts/page-smoke/home-list-cache.test.jsx
  extract_tokens R5 "$RAW"
  expect_row_test R5
  expect_token R5_TTL_HIT 1
  expect_token R5_TTL_EXPIRED_MISS 1
  expect_token R5_LRU_EVICTED 1
  expect_token R5_KEY_TENANT 1
  expect_token R5_KEY_EMPTY 1
  expect_token R5_CLEAR_EMPTIES 1
  expect_token R5_OK 1
  finish R5-cache-unit.txt
  ;;
r6)
  run_file R6 scripts/page-smoke/home-sort.test.jsx
  extract_tokens R6 "$RAW"
  expect_row_test R6
  expect_token R6_WEAPP_DIDSHOW_REFETCH 3
  expect_token R6_WEAPP_CACHE_CLEARED 1
  expect_token R6_H5_REMOUNT_CACHE_REUSED 0
  expect_token R6_OK 1
  finish R6-invalidation.txt
  ;;
r7)
  # C9：r7 同时跑纯函数用例与页面渲染用例（t3 提交后判据来自真实 DOM）。
  run_file R7 scripts/page-smoke/home-list-cache.test.jsx scripts/page-smoke/home-sort.test.jsx
  extract_tokens R7 "$RAW"
  expect_row_test R7
  expect_token R7_DISABLED_LOGS 0
  expect_token R7_ENABLED_MARKS 4
  expect_token R7_MARK_KEYS 4
  expect_token R7_T3_AFTER_COMMIT 1
  # 负例（Rev 4 要求「DOM 仍旧序 ⇒ 判红」）：排序前 DOM 不得满足 AFTER_COMMIT 判据。
  expect_token R7_DOM_ORDER_SENSITIVE_NEG 1
  expect_token R7_T3_GT_T2 1
  expect_token R7_T3_SAME_TICK_NEG 1
  expect_token R7_T3_MISSING_NEG 1
  expect_token R7_CLOCK_INJECTABLE 1
  expect_token R7_OK 1
  finish R7-perf-meter.txt
  ;;
r8)
  # D12: targeted smoke only — the two #2993 test files, with explicit file
  # arguments (never the whole page-smoke suite; that belongs to batch #2450).
  TARGETED_FILES=(scripts/page-smoke/home-sort.test.jsx scripts/page-smoke/home-list-cache.test.jsx)
  # D11 / Rev 4: 排除集合**必须为空**（#2994 已 CLOSED，#2964 修复合入 develop）。
  # 任何红文件都不得被排除来让本行变绿；出现失败即 FAIL。
  BASELINE_RED_FILES=()
  LINT_FILES=(
    src/pages/Home.jsx
    src/pages-weapp/Home.jsx
    src/utils/homeSort.js
    src/utils/homeListCache.js
    src/utils/homePerf.js
    scripts/page-smoke/taro-stub.js
  )

  echo "R8_TARGETED_FILES=$(( ${#TARGETED_FILES[@]} + 0 ))" >> "$LOG"
  [ "${#TARGETED_FILES[@]}" = "2" ] || { echo "ASSERT_FAIL: targeted files != 2" >&2; RC=1; }

  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "${TARGETED_FILES[@]}" ) > "$RAW" 2>&1
  VITEST_RC=$?
  echo "VITEST_EXIT_R8=$VITEST_RC" >> "$LOG"
  [ "$VITEST_RC" = "0" ] || RC=1
  grep -E '^(Test Files|Tests) ' "$RAW" >> "$LOG" 2>/dev/null || true
  FAILED_COUNT="$(grep -oE 'Tests +[0-9]+ failed' "$RAW" | head -1 | grep -oE '[0-9]+' || echo 0)"
  [ -n "$FAILED_COUNT" ] || FAILED_COUNT=0
  if [ "$VITEST_RC" != "0" ] && [ "$FAILED_COUNT" = "0" ]; then FAILED_COUNT=1; fi
  echo "R8_TARGETED_FAILED=$FAILED_COUNT" >> "$LOG"
  [ "$FAILED_COUNT" = "0" ] || RC=1

  ( cd "$FM" && heavy npx eslint "${LINT_FILES[@]}" ) > "$RAW" 2>&1
  ESLINT_RC=$?
  ESLINT_ERRORS="$(grep -E '^ +[0-9]+:[0-9]+ +error ' "$RAW" | wc -l | tr -d ' ')"
  echo "ESLINT_EXIT_R8=$ESLINT_RC" >> "$LOG"
  echo "R8_ESLINT_ERRORS=$ESLINT_ERRORS" >> "$LOG"
  [ "$ESLINT_ERRORS" = "0" ] || RC=1
  if [ "$ESLINT_RC" != "0" ] && [ "$ESLINT_ERRORS" = "0" ]; then RC=1; fi

  # Baseline Red Register / D11：排除集合必须是空集。定向套件出现任何红文件
  # → RC=1（VITEST_RC 判定），不得再把红文件登记为“已排除”来保持绿色。
  echo "R8_BASELINE_EXCLUDED=${#BASELINE_RED_FILES[@]}" >> "$LOG"
  [ "${#BASELINE_RED_FILES[@]}" = "0" ] || { echo "ASSERT_FAIL: baseline exclusion set must be empty" >&2; RC=1; }

  R8_OK=1
  [ "$RC" = "0" ] || R8_OK=0
  echo "R8_OK=$R8_OK" >> "$LOG"
  finish R8-verify.txt
  ;;
r9)
  FRONT="docs/topics/frontpage.md"
  PARITY="docs/cases/h5-weapp-differences.md"

  doc_token() { # KEY FILE PATTERN
    if grep -Fq -- "$3" "$2" 2>/dev/null; then echo "$1=1" >> "$LOG"; else echo "$1=0" >> "$LOG"; RC=1; fi
  }
  doc_token R9_DOC_PARALLEL "$FRONT" '并发取数（#2993）'
  doc_token R9_DOC_TRIM "$FRONT" '卡片载荷白名单（#2993）'
  doc_token R9_DOC_CACHE_TTL "$FRONT" 'TTL 60s、LRU 3 条'
  doc_token R9_DOC_PARITY "$PARITY" '首页价格排序实例缓存与失效'

  expect_token R9_DOC_PARALLEL 1
  expect_token R9_DOC_TRIM 1
  expect_token R9_DOC_CACHE_TTL 1
  expect_token R9_DOC_PARITY 1
  echo "R9_OK=$([ "$RC" = "0" ] && echo 1 || echo 0)" >> "$LOG"
  finish R9-doc.txt
  ;;
esac
