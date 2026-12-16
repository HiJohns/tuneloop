#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3108.sh — evidence runner for #3108
#   [Bug] 购物车批量结算忽略勾选：只选 1 件仍按全部商品结算
#
# 用法：bash scripts/verify-3108.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3108/R1-render-selection.txt
#       jsdom 真实 `render(` + `fireEvent`：购物车写入快照（勾选意图 + 全量指纹）/
#       weapp 批量结算页只渲染勾选项 / H5 批量结算页同口径 / 过期快照整体退回全量 /
#       无快照回退全量 / 修前规则自证伪
#       → SNAPSHOT_ITEMS / SNAPSHOT_SELECTED_IDS / SNAPSHOT_SIG_MATCH / WEAPP_ROWS
#         / H5_ROWS / EXCLUDED_SN_ABSENT / TOTAL_SELECTED_ONLY / STALE_FALLBACK_ROWS
#         / NO_SNAPSHOT_ROWS / LEGACY_NAIVE_ROWS / VITEST_EXIT
#         （附加可视行，非合同 token：RENTED_SELECTED_IDS / RENTED_SN_ABSENT ——
#           Round 1 审计 Bug 1 的「已租出条目不得进结算快照」负例）
#   r2  docs/evidence/3108/R2-weapp-artifact.txt
#       `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp`，对编译产物 JS 做签名窗口
#       探针（`cart_sig` 与 `selected_ids` 在 ≤240 字符窗口内共现 = 唯一判定进了产物），
#       含探针自证伪、原生标签 0、新增禁区类 0
#       → WEAPP_BUILD_EXIT / PRODUCT_RESOLVER / PROBE_SELFTEST / NATIVE_HTML_TAGS
#         / FORBIDDEN_CLASS_ADDED
#   r3  docs/evidence/3108/R3-docs.txt
#       `docs/spec/ui/ui.md` §2.7 结算取数契约 / `docs/cases/cart.md`「批量结算取数（#3108）」
#       / `docs/cases/cases.md` 两处「结算页只包含勾选项」（内容锚定，只截取对应小节）
#       → DOCS_EXIT / UI_SELECTION_SPEC / CASE_SELECTION_SPEC / DOCS_CASE_CATALOG
#   r4  docs/evidence/3108/R4-cart-checkout-regression.txt
#       既有 9 个 cart/checkout 冒烟用例回归，且这 9 个文件未被本单改动
#       → CART_CHECKOUT_REGRESSION_FILES / CART_CHECKOUT_REGRESSION_EXIT
#         / CART_CHECKOUT_REGRESSION_UNCHANGED
#   r5  docs/evidence/3108/R5-eslint.txt
#       5 个变更源文件的 ESLint（no-undef 必须为 0；新增用例另跑 `--no-ignore`）
#       → ESLINT_EXIT / LINT_NO_UNDEF / LINT_FILES_EXPECTED / LINT_FILES_COVERED
#         / LINT_FILES_MISSING / MJS_CANARY_NO_UNDEF
#       覆盖判定（#3111）：`LINT_EXPECTED=` 只是声明的期望清单，**实际覆盖**由
#       `eslint --format json` 的结果集推导（`LINT_COVERED=`），规则是否真的对该
#       扩展名生效由 `.mjs` 金丝雀 `no-undef` 条数判定（`MJS_CANARY_NO_UNDEF=1`），
#       因为 flat config 下未被 `files` 匹配的文件照样出现在 JSON 里（msgs=0）。
#       负例（可执行，会让本行判红）：删掉任一文件的 lint 结果 →
#       `LINT_FILES_MISSING>0`；把 `mjs` 从 `frontend-mobile/eslint.config.mjs`
#       的 `files` 移除 → `MJS_CANARY_NO_UNDEF=0`；两者都会打印
#       `COVERAGE_ASSERT: FAIL` 并以 exit 1 收尾。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（vitest / eslint / npm run build:weapp）经 scripts/heavy-run.sh
#     （host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...`（P20）：全量由 Gate-Board #2450 承担；
#     `npm run build:weapp` 是 r2 的必要证据命令，在本单执行。
#
# 产物生成顺序（重要）：`verify_lib_finish` 会对账**全部**合同行，因此在其余四份产物
# 落盘之前先跑 r2 会得 RESULT: FAIL。推荐顺序：
#   r3 → r5 → r4 → r1 → r2（此时五份产物齐备，r2 判绿）→ 再跑其余（幂等重写为 PASS）。
# 五份产物齐备后任意模式重跑均判绿，且每个模式只做一次重命令。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="362989f1402e29346b4a8180dd4436a4520e846e"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,46p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3108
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

# log_token NAME LOG [DEFAULT] — 采集 `NAME=<int>`（vitest reporter 可能给行加前缀/缩进）。
log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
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

# run_vitest <log> <test-file...> — 缺基础设施时显式判红（不 skip 过绿）。
run_vitest() {
  local log="$1"
  shift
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

# ---------------------------------------------------------------------------
# r2 探针：签名窗口（禁止整文件单关键字 grep —— 同文件恒真，探针失去可证伪性）。
# ---------------------------------------------------------------------------
PROBE_PY="$WORK/probe.py"
cat > "$PROBE_PY" <<'PROBE_PY_EOF'
import os
import re
import sys

ANCHOR = 'cart_sig'
PEER = 'selected_ids'
WINDOW = 240


def signature_window(src):
    """唯一判定的签名（cart_sig + selected_ids）是否在同一 ≤240 字符窗口内共现。"""
    for m in re.finditer(re.escape(ANCHOR), src):
        start = max(0, m.start() - WINDOW)
        end = min(len(src), m.start() + WINDOW)
        frag = src[start:end]
        if PEER in frag:
            return True
    return False


dist = os.environ['DIST']
scanned = 0
hits = []
for root, _dirs, files in os.walk(dist):
    for name in files:
        if not name.endswith('.js'):
            continue
        path = os.path.join(root, name)
        scanned += 1
        try:
            src = open(path, encoding='utf-8', errors='replace').read()
        except OSError:
            continue
        if ANCHOR not in src:
            continue
        if signature_window(src):
            hits.append(os.path.relpath(path, dist))

print(f"# scanned js files: {scanned}")
for h in hits[:10]:
    print(f"PRODUCT_RESOLVER_FILE={h}")
print(f"PRODUCT_RESOLVER={1 if hits else 0}")

# 探针自证伪：缺任一项、或两项相距 > 2×WINDOW 都必须不命中。
seed = 'cartSignature=e=>e.map(i=>i.id).join("|"),{selected_ids:t,cart_sig:n}'
missing_peer = 'cartSignature=e=>e.map(i=>i.id).join("|"),cart_sig:n'
missing_anchor = 'selected_ids:t,selectedItems:o'
far_apart = 'cart_sig:' + ('x' * (WINDOW * 3)) + 'selected_ids:'
selftest = (
    signature_window(seed)
    and not signature_window(missing_peer)
    and not signature_window(missing_anchor)
    and not signature_window(far_apart)
)
print(f"PROBE_SELFTEST={1 if selftest else 0}")
if not hits:
    sys.exit(1)
PROBE_PY_EOF

case "$MODE" in
  r1)
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      for t in SNAPSHOT_ITEMS SNAPSHOT_SELECTED_IDS SNAPSHOT_SIG_MATCH WEAPP_ROWS H5_ROWS \
               EXCLUDED_SN_ABSENT TOTAL_SELECTED_ONLY STALE_FALLBACK_ROWS NO_SNAPSHOT_ROWS \
               LEGACY_NAIVE_ROWS RENTED_SELECTED_IDS RENTED_SN_ABSENT; do
        emit "$t" 0
      done
      emit VITEST_EXIT 2
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    run_vitest "$WORK/vitest.log" scripts/page-smoke/checkout-selection-3108.test.jsx
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(SNAPSHOT_|RENTED_|WEAPP_ROWS|H5_ROWS|EXCLUDED_SN_ABSENT|TOTAL_SELECTED_ONLY|STALE_FALLBACK_ROWS|NO_SNAPSHOT_ROWS|LEGACY_NAIVE_ROWS|Tests |Test Files|not ok|FAIL)" \
      "$WORK/vitest.clean.log" | tail -25

    emit SNAPSHOT_ITEMS "$(log_token SNAPSHOT_ITEMS "$WORK/vitest.clean.log" 0)"
    emit SNAPSHOT_SELECTED_IDS "$(log_token SNAPSHOT_SELECTED_IDS "$WORK/vitest.clean.log" 0)"
    emit SNAPSHOT_SIG_MATCH "$(log_token SNAPSHOT_SIG_MATCH "$WORK/vitest.clean.log" 0)"
    emit WEAPP_ROWS "$(log_token WEAPP_ROWS "$WORK/vitest.clean.log" 0)"
    emit H5_ROWS "$(log_token H5_ROWS "$WORK/vitest.clean.log" 0)"
    emit EXCLUDED_SN_ABSENT "$(log_token EXCLUDED_SN_ABSENT "$WORK/vitest.clean.log" 0)"
    emit TOTAL_SELECTED_ONLY "$(log_token TOTAL_SELECTED_ONLY "$WORK/vitest.clean.log" 0)"
    emit STALE_FALLBACK_ROWS "$(log_token STALE_FALLBACK_ROWS "$WORK/vitest.clean.log" 0)"
    emit NO_SNAPSHOT_ROWS "$(log_token NO_SNAPSHOT_ROWS "$WORK/vitest.clean.log" 0)"
    emit LEGACY_NAIVE_ROWS "$(log_token LEGACY_NAIVE_ROWS "$WORK/vitest.clean.log" 0)"
    # 附加证据行（非合同 token）：Round 1 审计 Bug 1 的「已租出条目不得进结算快照」。
    emit RENTED_SELECTED_IDS "$(log_token RENTED_SELECTED_IDS "$WORK/vitest.clean.log" 0)"
    emit RENTED_SN_ABSENT "$(log_token RENTED_SN_ABSENT "$WORK/vitest.clean.log" 0)"
    emit VITEST_EXIT "$VITEST_EXIT"
    if [ "$VITEST_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      tail -40 "$WORK/vitest.clean.log" >&2
    fi
    ;;

  r2)
    DIST="frontend-mobile/dist-weapp"
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      emit WEAPP_BUILD_EXIT 2
    else
      # 不复用旧产物：先删干净再构建（脏产物会让 PRODUCT_RESOLVER 恒真）。
      rm -rf "$DIST"
      (
        cd "$REPO/frontend-mobile" || exit 2
        node22_env
        heavy npm run build:weapp
      ) > "$WORK/build.log" 2>&1
      BUILD_EXIT=$?
      strip_ansi "$WORK/build.log" > "$WORK/build.clean.log"
      tail -5 "$WORK/build.clean.log"
      emit WEAPP_BUILD_EXIT "$BUILD_EXIT"
      if [ "$BUILD_EXIT" -ne 0 ]; then
        echo "--- build output (tail) ---" >&2
        tail -30 "$WORK/build.clean.log" >&2
      fi
    fi

    if [ ! -d "$DIST" ]; then
      echo "MISSING_ARTIFACT: $DIST" >&2
      emit PRODUCT_RESOLVER 0
      emit PROBE_SELFTEST 0
    else
      DIST="$(cd "$DIST" && pwd)" python3 "$PROBE_PY" > "$WORK/probe.log" 2>&1
      PROBE_EXIT=$?
      cat "$WORK/probe.log"
      emit PRODUCT_RESOLVER "$(log_token PRODUCT_RESOLVER "$WORK/probe.log" 0)"
      emit PROBE_SELFTEST "$(log_token PROBE_SELFTEST "$WORK/probe.log" 0)"
      if [ "$PROBE_EXIT" -ne 0 ]; then
        echo "PROBE: checkout selection resolver not found in weapp artifact (exit=$PROBE_EXIT)" >&2
      fi
    fi

    # weapp 可达路径不得出现原生 HTML 交互/媒体标签（base.wxml 是运行时基座，排除）。
    NATIVE_HITS=""
    if [ -d "$DIST" ]; then
      NATIVE_HITS="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$DIST" \
        --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' || true)"
    fi
    if [ -z "$NATIVE_HITS" ]; then
      emit NATIVE_HTML_TAGS 0
    else
      printf '%s\n' "$NATIVE_HITS"
      emit NATIVE_HTML_TAGS "$(printf '%s\n' "$NATIVE_HITS" | wc -l | tr -d ' ')"
    fi

    # fix commit 在 3 个触点的新增行不得引入 weapp 禁区类（本单不改 className）。
    FIX_SHA_FOR_DIFF="$(git rev-parse "${FIX_REF:-HEAD}")"
    ADDED="$(git diff "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" -- \
      frontend-mobile/src/pages/Cart.jsx \
      frontend-mobile/src/pages/Checkout.jsx \
      frontend-mobile/src/pages-weapp/Checkout.jsx 2>/dev/null \
      | grep -E '^\+' | grep -v '^+++' || true)"
    FORBIDDEN="$(printf '%s\n' "$ADDED" \
      | grep -E 'text-\[|space-y|space-x|active:|hover:|focus:|first:|last:|sm:|md:|lg:|bg-[a-z]+-[0-9]+/[0-9]|w-[0-9]+/[0-9]|top-[0-9]+/[0-9]' || true)"
    if [ -z "$FORBIDDEN" ]; then
      emit FORBIDDEN_CLASS_ADDED 0
    else
      printf '%s\n' "$FORBIDDEN"
      emit FORBIDDEN_CLASS_ADDED "$(printf '%s\n' "$FORBIDDEN" | wc -l | tr -d ' ')"
    fi
    ;;

  r3)
    UI_DOC="docs/spec/ui/ui.md"
    CART_CASE="docs/cases/cart.md"
    CASES_DOC="docs/cases/cases.md"

    # 只截取 §2.7 购物车页一节，避免把整份 ui.md 当证据。
    awk '/^### 2\.7 购物车页/{on=1} on && /^### 2\.8 /{exit} on{print}' "$UI_DOC" > "$WORK/ui-section.md"
    awk '/^### 批量结算取数（#3108）/{on=1} on && /^## /{exit} on{print}' "$CART_CASE" > "$WORK/cart-section.md"

    echo "# --- $UI_DOC §2.7（结算取数契约）---"
    grep -n "批量结算取数\|结算页只包含勾选项\|cart_checkout\|selected_ids\|cart_sig\|整体退回全量\|checkoutSelection.mjs" \
      "$WORK/ui-section.md" || true
    echo "# --- $CART_CASE 批量结算取数（#3108）---"
    cat "$WORK/cart-section.md"

    UI_HITS=0
    for needle in '结算页只包含勾选项' 'cart_checkout' 'selected_ids' 'cart_sig' '整体退回全量' 'checkoutSelection.mjs'; do
      if grep -Fq -- "$needle" "$WORK/ui-section.md"; then UI_HITS=$((UI_HITS + 1)); fi
    done
    UI_SELECTION_SPEC=0
    [ "$UI_HITS" -eq 6 ] && UI_SELECTION_SPEC=1
    echo "# $UI_DOC selection-contract markers: $UI_HITS/6"

    CASE_HITS=0
    for needle in 'selected_ids' 'cart_sig' '整体退回全量' '无快照回退全量' '成功后清理' 'checkoutSelection.mjs'; do
      if grep -Fq -- "$needle" "$WORK/cart-section.md"; then CASE_HITS=$((CASE_HITS + 1)); fi
    done
    CASE_SELECTION_SPEC=0
    [ "$CASE_HITS" -eq 6 ] && CASE_SELECTION_SPEC=1
    echo "# $CART_CASE selection-contract markers: $CASE_HITS/6"

    CATALOG_HITS="$(grep -c -F -- '结算页只包含勾选项' "$CASES_DOC" 2>/dev/null || true)"
    CATALOG_HITS="${CATALOG_HITS:-0}"
    DOCS_CASE_CATALOG=0
    [ "$CATALOG_HITS" -ge 2 ] && DOCS_CASE_CATALOG=1
    echo "# $CASES_DOC '结算页只包含勾选项' hits: $CATALOG_HITS (need >=2)"

    emit UI_SELECTION_SPEC "$UI_SELECTION_SPEC"
    emit CASE_SELECTION_SPEC "$CASE_SELECTION_SPEC"
    emit DOCS_CASE_CATALOG "$DOCS_CASE_CATALOG"
    DOCS_EXIT=1
    if [ "$UI_SELECTION_SPEC" = "1" ] && [ "$CASE_SELECTION_SPEC" = "1" ] && [ "$DOCS_CASE_CATALOG" = "1" ]; then
      DOCS_EXIT=0
    fi
    emit DOCS_EXIT "$DOCS_EXIT"
    ;;

  r4)
    CART_CHECKOUT_TESTS=(
      scripts/page-smoke/cart-checkbox-2616.test.jsx
      scripts/page-smoke/cart-empty-state-3073.test.jsx
      scripts/page-smoke/cart-header-2616.test.jsx
      scripts/page-smoke/cart-item-nav-2963.test.jsx
      scripts/page-smoke/cart-rented-out-label-2735.test.jsx
      scripts/page-smoke/checkout-address-save-2774.test.jsx
      scripts/page-smoke/checkout-batch-total-2436.test.jsx
      scripts/page-smoke/checkout-duplicate-address-2979.test.jsx
      scripts/page-smoke/checkout-notice-styles-3081.test.jsx
    )
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      emit CART_CHECKOUT_REGRESSION_FILES 0
      emit CART_CHECKOUT_REGRESSION_EXIT 2
      emit CART_CHECKOUT_REGRESSION_UNCHANGED 0
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    run_vitest "$WORK/vitest.log" "${CART_CHECKOUT_TESTS[@]}"
    CART_CHECKOUT_REGRESSION_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    grep -E "^(Tests |Test Files |not ok|FAIL)" "$WORK/vitest.clean.log" | tail -10
    if [ "$CART_CHECKOUT_REGRESSION_EXIT" -ne 0 ]; then
      echo "--- vitest output (tail) ---" >&2
      tail -40 "$WORK/vitest.clean.log" >&2
    fi

    CART_CHECKOUT_REGRESSION_FILES=0
    for t in "${CART_CHECKOUT_TESTS[@]}"; do
      if [ -f "frontend-mobile/$t" ]; then CART_CHECKOUT_REGRESSION_FILES=$((CART_CHECKOUT_REGRESSION_FILES + 1)); fi
    done

    # 验收规则不得随实现一起改：这 9 个既有用例文件必须不在 fix commit 的改动集合里。
    FIX_SHA_FOR_DIFF="$(git rev-parse "${FIX_REF:-HEAD}")"
    CHANGED="$(git diff --name-only "$FIX_SHA_FOR_DIFF^" "$FIX_SHA_FOR_DIFF" 2>/dev/null || true)"
    CART_CHECKOUT_REGRESSION_UNCHANGED=1
    for t in "${CART_CHECKOUT_TESTS[@]}"; do
      if printf '%s\n' "$CHANGED" | grep -Fxq -- "frontend-mobile/$t"; then
        echo "REGRESSION_FILE_MODIFIED=$t"
        CART_CHECKOUT_REGRESSION_UNCHANGED=0
      fi
    done

    emit CART_CHECKOUT_REGRESSION_FILES "$CART_CHECKOUT_REGRESSION_FILES"
    emit CART_CHECKOUT_REGRESSION_EXIT "$CART_CHECKOUT_REGRESSION_EXIT"
    emit CART_CHECKOUT_REGRESSION_UNCHANGED "$CART_CHECKOUT_REGRESSION_UNCHANGED"
    ;;

  r5)
    LINT_FILES=(
      src/utils/checkoutSelection.mjs
      src/pages/Cart.jsx
      src/pages/Checkout.jsx
      src/pages-weapp/Checkout.jsx
      scripts/page-smoke/checkout-selection-3108.test.jsx
    )
    if ! ensure_frontend_deps; then
      echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
      emit ESLINT_EXIT 2
      emit LINT_NO_UNDEF 0
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/eslint" ]; then
      echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/eslint not found" >&2
      emit ESLINT_EXIT 2
      emit LINT_NO_UNDEF 0
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    printf 'LINT_EXPECTED=%s\n' "${LINT_FILES[@]}"
    (
      cd "$REPO/frontend-mobile" || exit 2
      node22_env >/dev/null
      heavy ./node_modules/.bin/eslint "${LINT_FILES[@]}"
    ) > "$WORK/eslint.log" 2>&1
    ESLINT_EXIT=$?
    # 页冒烟用例被项目 eslint 配置 `**/*.test.jsx` 全局忽略（既有约定），
    # 因此对新增用例再跑一次 `--no-ignore`，证明它自身也没有 no-undef。
    (
      cd "$REPO/frontend-mobile" || exit 2
      node22_env >/dev/null
      heavy ./node_modules/.bin/eslint --no-ignore \
        scripts/page-smoke/checkout-selection-3108.test.jsx
    ) > "$WORK/eslint-test.log" 2>&1
    ESLINT_TEST_EXIT=$?
    strip_ansi "$WORK/eslint.log" > "$WORK/eslint.clean.log"
    strip_ansi "$WORK/eslint-test.log" >> "$WORK/eslint.clean.log"
    cat "$WORK/eslint.clean.log"
    if [ "$ESLINT_TEST_EXIT" -ne 0 ]; then
      ESLINT_EXIT="$ESLINT_TEST_EXIT"
    fi
    LINT_NO_UNDEF="$(grep -c "no-undef" "$WORK/eslint.clean.log" 2>/dev/null || true)"
    LINT_NO_UNDEF="${LINT_NO_UNDEF:-0}"

    # --- 实际覆盖（#3111）：JSON 结果集 ⊇ 声明清单才算覆盖生效 -------------
    (
      cd "$REPO/frontend-mobile" || exit 2
      node22_env >/dev/null
      heavy ./node_modules/.bin/eslint --format json "${LINT_FILES[@]}" \
        > "$WORK/eslint.json" 2> "$WORK/eslint-json.err"
      heavy ./node_modules/.bin/eslint --no-ignore --format json \
        scripts/page-smoke/checkout-selection-3108.test.jsx \
        > "$WORK/eslint-noignore.json" 2> "$WORK/eslint-noignore.err"
    )
    : > "$WORK/covered.txt"
    for j in "$WORK/eslint.json" "$WORK/eslint-noignore.json"; do
      [ -s "$j" ] || continue
      jq -r '.[].filePath' "$j" 2>/dev/null \
        | sed -E 's#^.*/(src|scripts)/#/\1/#' >> "$WORK/covered.txt"
    done
    sort -u -o "$WORK/covered.txt" "$WORK/covered.txt"

    LINT_FILES_EXPECTED=0
    LINT_FILES_COVERED=0
    for f in "${LINT_FILES[@]}"; do
      LINT_FILES_EXPECTED=$((LINT_FILES_EXPECTED + 1))
      if grep -qxF -- "/$f" "$WORK/covered.txt"; then
        printf 'LINT_COVERED=%s\n' "$f"
        LINT_FILES_COVERED=$((LINT_FILES_COVERED + 1))
      fi
    done
    LINT_FILES_MISSING=$((LINT_FILES_EXPECTED - LINT_FILES_COVERED))

    # --- 规则是否真的对 `.mjs` 生效：金丝雀 no-undef（唯一判定）-----------
    printf 'export const __canary3108 = __canary3108UndefinedIdent;\n' \
      | ( cd "$REPO/frontend-mobile" || exit 2; node22_env >/dev/null; \
          heavy ./node_modules/.bin/eslint --stdin \
            --stdin-filename src/utils/canary-3108.mjs --format json ) \
        > "$WORK/canary.json" 2> "$WORK/canary.err"
    MJS_CANARY_NO_UNDEF="$(jq '[.[] | .messages[] | select(.ruleId=="no-undef")] | length' \
      "$WORK/canary.json" 2>/dev/null || true)"
    MJS_CANARY_NO_UNDEF="${MJS_CANARY_NO_UNDEF:-0}"

    emit LINT_FILES_EXPECTED "$LINT_FILES_EXPECTED"
    emit LINT_FILES_COVERED "$LINT_FILES_COVERED"
    emit LINT_FILES_MISSING "$LINT_FILES_MISSING"
    emit MJS_CANARY_NO_UNDEF "$MJS_CANARY_NO_UNDEF"
    emit ESLINT_EXIT "$ESLINT_EXIT"
    emit LINT_NO_UNDEF "$LINT_NO_UNDEF"

    # 硬判定：覆盖缺失或金丝雀抓不到 → 本行判红（不得只看「路径行出现了」）。
    if [ "$LINT_FILES_MISSING" -ne 0 ] || [ "$MJS_CANARY_NO_UNDEF" -ne 1 ]; then
      echo "COVERAGE_ASSERT: FAIL"
      verify_lib_result fail
      exit 1
    fi
    echo "COVERAGE_ASSERT: PASS"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?
