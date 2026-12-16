#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3110.sh — evidence runner for #3110
#   `resolveCheckoutItems` 对「旧格式快照」（只有 items，无 selected_ids / cart_sig）
#   解析为空时不回退 → 结算页误渲染「购物车为空」
#
# 用法：bash scripts/verify-3110.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3110/R1-render-legacy-snapshot.txt
#       jsdom 真实 render()：旧格式快照（无交集）在 H5 与 weapp 两端整体退回全量 2 件、
#       不出现「购物车为空」；同文件 C1–C7（只结算勾选项 / cart_sig 不匹配 / 无快照 /
#       已租出剔除）不回退；修前规则自证伪 → R1_* tokens + R1_VITEST_EXIT
#   r2  docs/evidence/3110/R2-resolve-matrix.txt
#       唯一判定 resolveCheckoutItems 的 8 种输入形态（纯函数，无渲染）
#       + 模块源码静态断言（空结果兜底存在 / 仍按当前购物车过滤）→ R2_* tokens
#   r3  docs/evidence/3110/R3-cart-checkout-regression.txt
#       既有 12 个 cart/checkout 用例一次 vitest 回归，且断言 fix commit 未改动这 12 个
#       文件（#2616 / #2735 / #2963 / #3073 / #2962 / #3109 / #2774 / #2436 / #2979 / #3081
#       语义不回退）
#   r4  docs/evidence/3110/R4-docs-eslint.txt
#       docs/cases/cart.md「批量结算取数（#3108）」+ docs/spec/ui/ui.md §2.7 的旧格式
#       回退条口径（不得写成「旧格式一律全量」/不得承诺空态）+ 3 个变更前端文件 ESLint
#       （no-undef 必须 0）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（vitest / eslint）经 `~/.config/opencode/scripts/heavy-run.sh`
#     （host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...`（P20）：全量由 Gate-Board #2450 承担。
#
# 产物生成顺序（重要）：`verify_lib_finish` 对账**全部**合同行，因此在其余三份产物
# 落盘前先跑会得 RESULT: FAIL。推荐 r4 → r3 → r2 → r1 各落盘一次，再按需重跑即全绿。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="c0677bb63160039fdf8c11bfd20187f366b691f8"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3110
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
printf 'FIX_REF=%s\n' "$FIX_REF"

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# log_token NAME LOG [DEFAULT] — 采集独占一行的 `NAME=<int>`。
# 必须锚定整行：vitest 失败报告会把源码片段（`61| emit('R2_...=1')`）
# 打进日志，宽松匹配会把「测试没跑到」误判成 token=1（红产物假绿）。
log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -E "^[[:space:]]*${name}=[0-9]+[[:space:]]*$" "$file" 2>/dev/null \
    | tail -n 1 | tr -d '[:space:]' | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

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

# run_vitest <log> <test-file>... — 缺基础设施时显式判红（不 skip 过绿）。
run_vitest() {
  local log="$1"; shift
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found" > "$log"
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$@" --reporter=verbose
  ) > "$log" 2>&1
}

# run_case <log> <token...> -- <test-file>...
# EXIT_TOKEN 覆盖退出码 token 名（默认 VITEST_EXIT）。
run_case() {
  local log="$1"; shift
  local exit_token="${EXIT_TOKEN:-VITEST_EXIT}"
  local tokens=()
  while [ "$1" != "--" ]; do tokens+=("$1"); shift; done
  shift
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    local t
    for t in "${tokens[@]}"; do emit "$t" 2; done
    emit "$exit_token" 2
    return 0
  fi
  run_vitest "$log" "$@"
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E "^[[:space:]]*(Tests |Test Files|FAIL|not ok)" "$log.clean" | tail -10
  local t
  for t in "${tokens[@]}"; do
    emit "$t" "$(log_token "$t" "$log.clean" 0)"
  done
  emit "$exit_token" "$rc"
  if [ "$rc" -ne 0 ]; then
    echo "--- vitest output (tail) ---" >&2
    tail -60 "$log.clean" >&2
  fi
  return 0
}

R1_FILE="scripts/page-smoke/checkout-selection-3108.test.jsx"
R2_FILE="scripts/page-smoke/checkout-selection-resolve-3110.test.jsx"
MODULE="frontend-mobile/src/utils/checkoutSelection.mjs"

case "$MODE" in
  r1)
    EXIT_TOKEN=R1_VITEST_EXIT run_case "$WORK/r1.log" \
      LEGACY_SNAPSHOT_WEAPP_ROWS LEGACY_SNAPSHOT_H5_ROWS LEGACY_SNAPSHOT_TOTAL \
      LEGACY_SNAPSHOT_EMPTY_STATE LEGACY_SNAPSHOT_PREFIX_ROWS \
      WEAPP_ROWS H5_ROWS EXCLUDED_SN_ABSENT TOTAL_SELECTED_ONLY \
      STALE_FALLBACK_ROWS NO_SNAPSHOT_ROWS R1_RENDER_ERRORS \
      -- "$R1_FILE"
    ;;

  r2)
    EXIT_TOKEN=R2_VITEST_EXIT run_case "$WORK/r2.log" \
      RESOLVE_LEGACY_NO_INTERSECTION RESOLVE_LEGACY_OVERLAP RESOLVE_LEGACY_EMPTY_ITEMS \
      RESOLVE_EMPTY_CART RESOLVE_NO_SNAPSHOT RESOLVE_SIG_MISMATCH RESOLVE_SIG_MATCH \
      RESOLVE_PREFIX_RULE_LEGACY \
      -- "$R2_FILE"

    # ---- 静态断言：兜底写在唯一判定模块内，且仍按当前购物车过滤 ----
    ROWS_HITS="$(grep -c "rows.length" "$MODULE" 2>/dev/null || true)"
    ROWS_HITS="${ROWS_HITS:-0}"
    MODULE_HAS_EMPTY_FALLBACK=0
    if [ "$ROWS_HITS" -ge 1 ]; then
      MODULE_HAS_EMPTY_FALLBACK=1
    fi
    echo "MODULE_ROWS_LENGTH_HITS=$ROWS_HITS"

    FILTER_HITS="$(grep -c "cart.filter" "$MODULE" 2>/dev/null || true)"
    FILTER_HITS="${FILTER_HITS:-0}"
    MODULE_FILTERS_CURRENT_CART=0
    if [ "$FILTER_HITS" -ge 1 ]; then
      MODULE_FILTERS_CURRENT_CART=1
    fi
    echo "MODULE_CART_FILTER_HITS=$FILTER_HITS"

    emit MODULE_HAS_EMPTY_FALLBACK "$MODULE_HAS_EMPTY_FALLBACK"
    emit MODULE_FILTERS_CURRENT_CART "$MODULE_FILTERS_CURRENT_CART"
    ;;

  r3)
    # 既有 12 个 cart/checkout 用例（#2616 / #2735 / #2963 / #3073 / #2962 / #3109 /
    # #2774 / #2436 / #2979 / #3081）
    REGRESSION_LIST=(
      scripts/page-smoke/cart-checkbox-2616.test.jsx
      scripts/page-smoke/cart-rented-out-label-2735.test.jsx
      scripts/page-smoke/cart-header-2616.test.jsx
      scripts/page-smoke/cart-item-nav-2963.test.jsx
      scripts/page-smoke/cart-empty-state-3073.test.jsx
      scripts/page-smoke/staff-cart-2962.test.jsx
      scripts/page-smoke/cart-didshow-rented-3109.test.jsx
      scripts/page-smoke/cart-reshow-h5-3109.test.jsx
      scripts/page-smoke/checkout-address-save-2774.test.jsx
      scripts/page-smoke/checkout-batch-total-2436.test.jsx
      scripts/page-smoke/checkout-duplicate-address-2979.test.jsx
      scripts/page-smoke/checkout-notice-styles-3081.test.jsx
    )
    FOUND=0
    EXISTING=()
    for f in "${REGRESSION_LIST[@]}"; do
      if [ -f "frontend-mobile/$f" ]; then
        FOUND=$((FOUND + 1))
        EXISTING+=("$f")
      else
        echo "MISSING_REGRESSION_FILE=$f" >&2
      fi
    done
    echo "REGRESSION_FILES_FOUND=$FOUND"

    EXIT_TOKEN=REGRESSION_EXIT run_case "$WORK/r3.log" -- "${EXISTING[@]}"
    emit REGRESSION_FILES "$FOUND"

    # 验收规则独立性：fix commit 不得改动这 12 个既有用例。
    REGRESSION_UNCHANGED=1
    if ! git diff --name-only "${FIX_REF}^" "$FIX_REF" > "$WORK/fixdiff.txt" 2>/dev/null; then
      echo "CANNOT_DIFF_FIX_COMMIT=$FIX_REF" >&2
      REGRESSION_UNCHANGED=0
    else
      sed 's/^/CHANGED_IN_FIX=/' "$WORK/fixdiff.txt"
      for f in "${REGRESSION_LIST[@]}"; do
        if grep -Fxq -- "frontend-mobile/$f" "$WORK/fixdiff.txt"; then
          echo "REGRESSION_FILE_MODIFIED_IN_FIX=$f" >&2
          REGRESSION_UNCHANGED=0
        fi
      done
    fi
    emit REGRESSION_UNCHANGED "$REGRESSION_UNCHANGED"
    ;;

  r4)
    CART_DOC="docs/cases/cart.md"
    UI_DOC="docs/spec/ui/ui.md"

    python3 - "$CART_DOC" "$UI_DOC" > "$WORK/doc.txt" <<'PY'
import sys

cart_path, ui_path = sys.argv[1], sys.argv[2]
cart = open(cart_path, encoding='utf-8').read()
ui = open(ui_path, encoding='utf-8').read()


def section_of(text, heading):
    start = text.find(heading)
    if start == -1:
        return ''
    end = text.find('\n#', start + len(heading))
    return text[start:end if end != -1 else len(text)]


cart_sec = section_of(cart, '### 批量结算取数')
ui_sec = section_of(ui, '批量结算取数')

# 旧格式回退条：必须点名「旧格式」+「无交集」+「全量」，且不得把可结算购物车
# 承诺成空态（cart.md 用「不得渲染「购物车为空」」，ui.md 用「为空时仍为空态」）。
cart_ok = all(k in cart_sec for k in ('旧格式', '无交集', '全量', '购物车为空'))
ui_ok = all(k in ui_sec for k in ('旧格式', '无交集', '全量', '为空态'))

legacy_lines = [ln for ln in (cart_sec + '\n' + ui_sec).splitlines() if '旧格式' in ln]
# 口径扩张（旧格式一律全量）与空态承诺都必须不存在。
expansion = any('一律' in ln for ln in legacy_lines)
promise_empty = any(
    '购物车为空' in ln and not ('不得' in ln or '不出现' in ln or '仍为' in ln)
    for ln in legacy_lines
)

print('DOC_CART_SEC_HAS_LEGACY=%d' % (1 if cart_ok else 0))
print('DOC_UI_SEC_HAS_LEGACY=%d' % (1 if ui_ok else 0))
print('DOC_LEGACY_LINES=%d' % len(legacy_lines))
print('DOC_CART_LEGACY_FALLBACK=%d' % (1 if cart_ok else 0))
print('DOC_UI_LEGACY_FALLBACK=%d' % (1 if ui_ok else 0))
print('DOC_NO_EMPTY_STATE_PROMISE=%d' % (1 if (not expansion and not promise_empty) else 0))
PY
    cat "$WORK/doc.txt"

    LINT_FILES=(
      src/utils/checkoutSelection.mjs
      scripts/page-smoke/checkout-selection-3108.test.jsx
      scripts/page-smoke/checkout-selection-resolve-3110.test.jsx
    )
    ESLINT_EXIT=0
    LINT_NO_UNDEF=0
    if ! ensure_frontend_deps || [ ! -x "$REPO/frontend-mobile/node_modules/.bin/eslint" ]; then
      echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/eslint not found" >&2
      ESLINT_EXIT=2
    else
      (
        cd "$REPO/frontend-mobile" || exit 2
        node22_env >/dev/null
        heavy ./node_modules/.bin/eslint --no-warn-ignored "${LINT_FILES[@]}"
      ) > "$WORK/eslint.log" 2>&1
      ESLINT_EXIT=$?
      strip_ansi "$WORK/eslint.log" > "$WORK/eslint.clean.log"
      grep -E "problems? \(|no-undef|^✖|^[0-9]+:[0-9]+ +error" "$WORK/eslint.clean.log" | tail -20 || true
      LINT_NO_UNDEF="$(grep -c "no-undef" "$WORK/eslint.clean.log" 2>/dev/null || true)"
      LINT_NO_UNDEF="${LINT_NO_UNDEF:-0}"
    fi
    for f in "${LINT_FILES[@]}"; do
      echo "LINT_FILE=frontend-mobile/$f"
    done

    emit DOC_CART_LEGACY_FALLBACK "$(log_token DOC_CART_LEGACY_FALLBACK "$WORK/doc.txt" 0)"
    emit DOC_UI_LEGACY_FALLBACK "$(log_token DOC_UI_LEGACY_FALLBACK "$WORK/doc.txt" 0)"
    emit DOC_NO_EMPTY_STATE_PROMISE "$(log_token DOC_NO_EMPTY_STATE_PROMISE "$WORK/doc.txt" 0)"
    emit ESLINT_EXIT "$ESLINT_EXIT"
    emit LINT_NO_UNDEF "$LINT_NO_UNDEF"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
