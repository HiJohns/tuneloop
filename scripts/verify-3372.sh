#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3372.sh — evidence runner for #3372
#   H5 `ScrollView` 的 `onScrollToLower` 在 H5（taro-shim = div）无效 → 触底分页不触发
#
# 用法：bash scripts/verify-3372.sh <r1|r2|r3|r4|r5|r6>
#   r1  docs/evidence/3372/R1-wrapper.txt
#       `ScrollView` 组件契约（jsdom 真实 render + fireEvent.scroll）：触底回调 /
#       非触底负例 / 默认 50 与 prop 覆盖 / 同位置去重 / ref 转发 / 专有 props 剥离 /
#       不可测量负例 / 调用方 onScroll 仍生效
#       → WRAPPER_* / VITEST_EXIT_WRAPPER
#   r2  docs/evidence/3372/R2-pages.txt
#       四页（我的维修 / 员工订单 / 丢失记录 / 我的租赁）各自「触底 → page=2 请求」
#       与「未触底不请求」负例 → *_PAGE2 / *_EARLY / PAGES_TOTAL / VITEST_EXIT_PAGES
#   r3  docs/evidence/3372/R3-prefix.txt
#       修前形态自证伪（ScrollView mock 回字符串 'div'）：同一夹具必须 0 个 page=2；
#       裸 div + onScrollToLower 机制用例 → PREFIX_*
#   r4  docs/evidence/3372/R4-regression.txt
#       既有 4 个用例（smoke / instrument-loss-2615 / home-sort /
#       home-default-category-3080）回归，且这 4 个文件未被本单改动
#       → REGRESSION_FILES / REGRESSION_EXIT / REGRESSION_UNCHANGED
#   r5  docs/evidence/3372/R5-docs.txt
#       文档口径（h5-weapp-differences §2 A29 + §4 C6 / ui.md §2.1a / frontpage §7）
#       → DIFF_TABLE_3372 / DIFF_DIVERGENCE_3381 / UI_SPEC_SCROLL_LOWER /
#         FRONTPAGE_STALE_GUIDANCE / DOCS_EXIT
#   r6  docs/evidence/3372/R6-static.txt
#       变更文件 ESLint（no-undef=0）+ weapp 构建链不经过 shim + 等价调用页与 weapp
#       副本零改动 + MyRepairs 仅改守卫一行 → ESLINT_EXIT / LINT_NO_UNDEF /
#         WEAPP_SHIM_ALIAS / CALLSITE_PAGES_UNCHANGED / NATIVE_COPY_TOUCHED /
#         MYREPAIRS_DIFF_1_1
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（vitest / eslint）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...` / `build:weapp`（P20）：全量由
#     Gate-Board #2450 承担；weapp 侧中性由 r6 的静态证明承担。
#
# 产物生成顺序（重要）：verify_lib_finish 对账**全部**合同行，因此在其余产物落盘
# 之前先跑会得 RESULT: FAIL。推荐顺序：
#   r5 → r6 → r4 → r1 → r3 → r2（六份齐备时判绿）→ 再按任意顺序重跑一遍。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="30b41902f5b7c0410745230d347cd0a8f733c7b9"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    sed -n '2,41p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3372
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

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# node22_env — Taro v4 在 Node 24 下报 `module is not defined`；本仓约定 v22。
node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; break; fi
  done
  node -v 2>/dev/null || echo unknown
}

# 干净 worktree 没有 node_modules（被 gitignore）：复用主工作树已安装的依赖。
ensure_frontend_deps() {
  [ -e "$REPO/frontend-mobile/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$REPO/frontend-mobile/node_modules" 2>/dev/null && return 0
  fi
  return 1
}

# token_value NAME TOKEN_FILE [default]
token_value() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "^${name}=[0-9]+$" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# run_vitest <log> <token-file> <test-file...>
run_vitest() {
  local log="$1" token_file="$2"
  shift 2
  : > "$token_file"
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found" > "$log"
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    VERIFY_TOKEN_FILE="$token_file" heavy ./node_modules/.bin/vitest run --config vitest.config.js "$@" --reporter=verbose
  ) > "$log" 2>&1
}

# 把 vitest 日志里的 token 行并入镜像文件（stdout 可能被并行用例交错）。
merge_log_tokens() {
  local log="$1" token_file="$2"
  local clean="$log.clean"
  strip_ansi "$log" > "$clean"
  if [ ! -s "$token_file" ]; then
    grep -E '^[A-Z][A-Z0-9_]*=[0-9]+$' "$clean" > "$token_file" 2>/dev/null || true
  else
    grep -E '^[A-Z][A-Z0-9_]*=[0-9]+$' "$clean" >> "$token_file" 2>/dev/null || true
  fi
  printf '%s\n' "$clean"
}

case "$MODE" in
  r1)
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      for t in WRAPPER_BOTTOM_FIRE WRAPPER_FAR_NO_FIRE WRAPPER_THRESHOLD_DEFAULT \
               WRAPPER_THRESHOLD_PROP WRAPPER_DEDUPE WRAPPER_REF_DOM \
               WRAPPER_PROPS_STRIPPED WRAPPER_USER_ONSCROLL WRAPPER_UNMEASURABLE; do
        emit "$t" 0
      done
      emit VITEST_EXIT_WRAPPER 2
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    run_vitest "$WORK/vitest.log" "$WORK/tokens.txt" "scripts/page-smoke/scroll-bridge-3372.test.jsx"
    VITEST_EXIT=$?
    CLEAN="$(merge_log_tokens "$WORK/vitest.log" "$WORK/tokens.txt")"
    grep -E "^(WRAPPER_|Tests |not ok|FAIL)" "$CLEAN" | tail -20
    for name in WRAPPER_BOTTOM_FIRE WRAPPER_FAR_NO_FIRE WRAPPER_THRESHOLD_DEFAULT \
                WRAPPER_THRESHOLD_PROP WRAPPER_DEDUPE WRAPPER_REF_DOM \
                WRAPPER_PROPS_STRIPPED WRAPPER_USER_ONSCROLL WRAPPER_UNMEASURABLE; do
      emit "$name" "$(token_value "$name" "$WORK/tokens.txt" 0)"
    done
    emit VITEST_EXIT_WRAPPER "$VITEST_EXIT"
    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      tail -40 "$CLEAN" >&2
    fi
    ;;

  r2)
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      for t in MYREPAIRS_PAGE2 MYREPAIRS_EARLY STAFFORDERS_PAGE2 STAFFORDERS_EARLY \
               LOSS_PAGE2 LOSS_EARLY LEASES_PAGE2 LEASES_EARLY PAGES_TOTAL; do
        emit "$t" 0
      done
      emit VITEST_EXIT_PAGES 2
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    run_vitest "$WORK/vitest.log" "$WORK/tokens.txt" "scripts/page-smoke/scroll-pagination-3372.test.jsx"
    VITEST_EXIT=$?
    CLEAN="$(merge_log_tokens "$WORK/vitest.log" "$WORK/tokens.txt")"
    grep -E "^((MYREPAIRS|STAFFORDERS|LOSS|LEASES)_|PAGES_TOTAL|Tests |not ok|FAIL)" "$CLEAN" | tail -20
    for name in MYREPAIRS_PAGE2 MYREPAIRS_EARLY STAFFORDERS_PAGE2 STAFFORDERS_EARLY \
                LOSS_PAGE2 LOSS_EARLY LEASES_PAGE2 LEASES_EARLY PAGES_TOTAL; do
      emit "$name" "$(token_value "$name" "$WORK/tokens.txt" 0)"
    done
    emit VITEST_EXIT_PAGES "$VITEST_EXIT"
    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      tail -40 "$CLEAN" >&2
    fi
    ;;

  r3)
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      emit PREFIX_PAGE2 1
      emit PREFIX_DIV_PROP_INERT 0
      emit PREFIX_SCROLL_EVENTS 0
      emit VITEST_EXIT_PREFIX 2
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    run_vitest "$WORK/vitest.log" "$WORK/tokens.txt" "scripts/page-smoke/scroll-prefix-3372.test.jsx"
    VITEST_EXIT=$?
    CLEAN="$(merge_log_tokens "$WORK/vitest.log" "$WORK/tokens.txt")"
    grep -E "^(PREFIX_|Tests |not ok|FAIL)" "$CLEAN" | tail -20
    # 缺 token 时用具名默认值判红（PREFIX_PAGE2 期望 0，缺失即无法证明自证伪）。
    emit PREFIX_PAGE2 "$(token_value PREFIX_PAGE2 "$WORK/tokens.txt" 1)"
    emit PREFIX_DIV_PROP_INERT "$(token_value PREFIX_DIV_PROP_INERT "$WORK/tokens.txt" 0)"
    emit PREFIX_SCROLL_EVENTS "$(token_value PREFIX_SCROLL_EVENTS "$WORK/tokens.txt" 0)"
    emit VITEST_EXIT_PREFIX "$VITEST_EXIT"
    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      tail -40 "$CLEAN" >&2
    fi
    ;;

  r4)
    REGRESSION_TESTS=(
      scripts/page-smoke/smoke.test.jsx
      scripts/page-smoke/instrument-loss-2615.test.jsx
      scripts/page-smoke/home-sort.test.jsx
      scripts/page-smoke/home-default-category-3080.test.jsx
    )
    REGRESSION_EXIT=2
    if ensure_frontend_deps; then
      run_vitest "$WORK/vitest.log" "$WORK/tokens.txt" "${REGRESSION_TESTS[@]}"
      REGRESSION_EXIT=$?
      CLEAN="$(merge_log_tokens "$WORK/vitest.log" "$WORK/tokens.txt")"
      grep -E "^(Tests |Test Files |not ok|FAIL)" "$CLEAN" | tail -10
      if [ "$REGRESSION_EXIT" -ne 0 ]; then
        echo "--- vitest output (tail) ---" >&2
        tail -40 "$CLEAN" >&2
      fi
    else
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    fi

    REGRESSION_FILES=0
    for t in "${REGRESSION_TESTS[@]}"; do
      if [ -f "frontend-mobile/$t" ]; then REGRESSION_FILES=$((REGRESSION_FILES + 1)); fi
    done

    # 验收规则不得随实现一起改：这 4 个既有用例文件必须不在 fix commit 的改动集合里。
    FIX_SHA_FOR_DIFF="$(git rev-parse "${FIX_REF:-HEAD}")"
    CHANGED="$(git diff --name-only "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" 2>/dev/null || true)"
    REGRESSION_UNCHANGED=1
    for t in "${REGRESSION_TESTS[@]}"; do
      if printf '%s\n' "$CHANGED" | grep -Fxq -- "frontend-mobile/$t"; then
        echo "REGRESSION_FILE_MODIFIED=$t"
        REGRESSION_UNCHANGED=0
      fi
    done

    emit REGRESSION_FILES "$REGRESSION_FILES"
    emit REGRESSION_EXIT "$REGRESSION_EXIT"
    emit REGRESSION_UNCHANGED "$REGRESSION_UNCHANGED"
    ;;

  r5)
    DIFF_DOC="docs/cases/h5-weapp-differences.md"
    UI_DOC="docs/spec/ui/ui.md"
    FRONTPAGE_DOC="docs/topics/frontpage.md"

    # §2 可被接受差异清单（到 §2.1 为止）
    awk '/^## 2\. 可被接受差异清单/{on=1} on && /^### 2\.1 /{exit} on{print}' "$DIFF_DOC" > "$WORK/sec2.md"
    # §4 已知真分歧（到 §5 为止）
    awk '/^## 4\. 已知真分歧/{on=1} on && /^## 5\. /{exit} on{print}' "$DIFF_DOC" > "$WORK/sec4.md"
    # ui.md §2.1a（到下一个 ### 为止）
    awk '/^### 2\.1a /{on=1} on && /^### 2\.1b /{exit} on && /^### 2\.2 /{exit} on{print}' "$UI_DOC" > "$WORK/sec21a.md"
    # frontpage §7（"## 七、首页乐器列表分页"，到下一个 ## 为止）
    awk '/^## 七、/{on=1; next} on && /^## /{exit} on{print}' "$FRONTPAGE_DOC" > "$WORK/sec7.md"

    # A29：同一行同时含 Issue 号 + onScrollToLower + lowerThreshold + 50 + 语义等价
    DIFF_TABLE_3372=0
    if [ -s "$WORK/sec2.md" ] && grep -F 'onScrollToLower' "$WORK/sec2.md" \
      | grep -F '#3372' | grep -F 'lowerThreshold' | grep -F '50' | grep -F '语义等价' >/dev/null; then
      DIFF_TABLE_3372=1
    fi

    # C6：同一行同时含 scrollX 与 #3381
    DIFF_DIVERGENCE_3381=0
    if [ -s "$WORK/sec4.md" ] && grep -F 'scrollX' "$WORK/sec4.md" | grep -F '#3381' >/dev/null; then
      DIFF_DIVERGENCE_3381=1
    fi

    # ui.md §2.1a：触底准则行（onScrollToLower + taro-shim 同段）
    UI_SPEC_SCROLL_LOWER=0
    if [ -s "$WORK/sec21a.md" ] && grep -F 'onScrollToLower' "$WORK/sec21a.md" >/dev/null \
      && grep -F 'taro-shim' "$WORK/sec21a.md" >/dev/null; then
      UI_SPEC_SCROLL_LOWER=1
    fi

    # frontpage：旧口径「H5 下该 prop 失效」必须已消失（同一行同时出现
    # onScrollToLower 与「失效」即为旧理由复苏），且给出新口径。
    FRONTPAGE_STALE_GUIDANCE=0
    if [ -s "$WORK/sec7.md" ]; then
      STALE=0
      STALE=$((STALE + $(grep -cF 'H5 下该 prop 失效' "$WORK/sec7.md" || true)))
      STALE=$((STALE + $(grep -F 'onScrollToLower' "$WORK/sec7.md" | grep -cF '失效' || true)))
      FRONTPAGE_STALE_GUIDANCE="$STALE"
    else
      echo "MISSING_SECTION: $FRONTPAGE_DOC §7" >&2
      FRONTPAGE_STALE_GUIDANCE=99
    fi
    echo "# ui.md §2.1a / frontpage §7 extracted: $(wc -l < "$WORK/sec21a.md") / $(wc -l < "$WORK/sec7.md") lines"
    grep -F '#3372' "$WORK/sec2.md" | head -1
    grep -F '#3381' "$WORK/sec4.md" | head -1

    DOCS_EXIT=1
    if [ "$DIFF_TABLE_3372" = "1" ] && [ "$DIFF_DIVERGENCE_3381" = "1" ] \
      && [ "$UI_SPEC_SCROLL_LOWER" = "1" ] && [ "$FRONTPAGE_STALE_GUIDANCE" = "0" ]; then
      DOCS_EXIT=0
    fi

    emit DOCS_EXIT "$DOCS_EXIT"
    emit DIFF_TABLE_3372 "$DIFF_TABLE_3372"
    emit DIFF_DIVERGENCE_3381 "$DIFF_DIVERGENCE_3381"
    emit UI_SPEC_SCROLL_LOWER "$UI_SPEC_SCROLL_LOWER"
    emit FRONTPAGE_STALE_GUIDANCE "$FRONTPAGE_STALE_GUIDANCE"
    ;;

  r6)
    ESLINT_TARGETS=(
      "src/taro-shim.js"
      "src/pages/MyRepairs.jsx"
      "scripts/page-smoke/scroll-bridge-3372.test.jsx"
      "scripts/page-smoke/scroll-pagination-3372.test.jsx"
      "scripts/page-smoke/scroll-prefix-3372.test.jsx"
    )
    ESLINT_EXIT=2
    if [ -x "$REPO/frontend-mobile/node_modules/.bin/eslint" ]; then
      (
        cd "$REPO/frontend-mobile" || exit 2
        node22_env >/dev/null
        heavy ./node_modules/.bin/eslint "${ESLINT_TARGETS[@]}"
      ) > "$WORK/eslint.log" 2>&1
      ESLINT_EXIT=$?
    else
      echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/eslint not found" >&2
    fi
    strip_ansi "$WORK/eslint.log" > "$WORK/eslint.clean.log"
    tail -20 "$WORK/eslint.clean.log"
    LINT_NO_UNDEF="$(grep -oE 'no-undef' "$WORK/eslint.clean.log" | wc -l | tr -d ' ')"
    case "${LINT_NO_UNDEF:-}" in ''|*[!0-9]*) LINT_NO_UNDEF=0 ;; esac

    # weapp 构建链（config/index.js）不得 alias @tarojs/components → weapp 不经过 shim。
    WEAPP_SHIM_ALIAS=0
    if [ -f frontend-mobile/config/index.js ] \
      && grep -F '@tarojs/components' frontend-mobile/config/index.js >/dev/null; then
      WEAPP_SHIM_ALIAS=1
    fi

    FIX_SHA_FOR_DIFF="$(git rev-parse "${FIX_REF:-HEAD}")"
    CHANGED="$(git diff --name-only "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" 2>/dev/null || true)"
    printf '%s\n' "$CHANGED" | sed '/^$/d'

    # 三个等价调用页必须零改动（本单 diff 内），weapp 原生副本同样零改动。
    CALLSITE_PAGES_UNCHANGED=0
    for p in \
      frontend-mobile/src/pages/StaffOrders.jsx \
      frontend-mobile/src/pages/InstrumentLossManage.jsx \
      frontend-mobile/src/pages/MyLeases.jsx; do
      if ! printf '%s\n' "$CHANGED" | grep -Fxq -- "$p"; then
        CALLSITE_PAGES_UNCHANGED=$((CALLSITE_PAGES_UNCHANGED + 1))
      else
        echo "CALLSITE_PAGE_MODIFIED=$p"
      fi
    done

    NATIVE_COPY_TOUCHED=0
    if printf '%s\n' "$CHANGED" | grep -Fxq -- 'frontend-mobile/src/pages-weapp/MyLeases.jsx'; then
      NATIVE_COPY_TOUCHED=1
    fi

    MYREPAIRS_DIFF_1_1=0
    NUMSTAT="$(git diff --numstat "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" -- frontend-mobile/src/pages/MyRepairs.jsx 2>/dev/null || true)"
    if [ "$(printf '%s' "$NUMSTAT" | awk '{print $1" "$2}')" = "1 1" ]; then
      MYREPAIRS_DIFF_1_1=1
    fi
    printf 'MYREPAIRS_NUMSTAT=%s\n' "${NUMSTAT:-<none>}"

    emit ESLINT_EXIT "$ESLINT_EXIT"
    emit LINT_NO_UNDEF "$LINT_NO_UNDEF"
    emit WEAPP_SHIM_ALIAS "$WEAPP_SHIM_ALIAS"
    emit CALLSITE_PAGES_UNCHANGED "$CALLSITE_PAGES_UNCHANGED"
    emit NATIVE_COPY_TOUCHED "$NATIVE_COPY_TOUCHED"
    emit MYREPAIRS_DIFF_1_1 "$MYREPAIRS_DIFF_1_1"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
